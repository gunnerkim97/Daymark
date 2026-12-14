// Daymark's optional macOS arm64 embedding helper. Pin the llama.cpp ABI in
// build-helper.sh. This process has no server, plugin discovery or model search.
#include "llama.h"
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>

namespace {
constexpr uint32_t dimension = 1024;
constexpr uint32_t max_tokens = 4352;
constexpr uint32_t max_sequences = 16;
constexpr uint32_t model_size = 639150592;
constexpr uint32_t ready = 0x31564d44; // DMV1, little endian
constexpr char sha256[] = "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439";
using Input = std::vector<llama_token>;

bool valid_model(int fd) {
    struct stat info{};
    if (fstat(fd, &info) != 0 || !S_ISREG(info.st_mode) || info.st_size != model_size) return false;
    void * bytes = mmap(nullptr, model_size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (bytes == MAP_FAILED) return false;
    std::array<unsigned char, CC_SHA256_DIGEST_LENGTH> hash{};
    CC_SHA256(bytes, model_size, hash.data());
    munmap(bytes, model_size);
    char digest[2 * CC_SHA256_DIGEST_LENGTH + 1]{};
    for (size_t i = 0; i < hash.size(); ++i) {
        std::snprintf(digest + 2 * i, 3, "%02x", hash[i]);
    }
    return std::strcmp(digest, sha256) == 0;
}

bool read_inputs(const llama_vocab * vocab, uint32_t count, std::vector<Input> & inputs) {
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t length = 0;
        if (std::fread(&length, sizeof(length), 1, stdin) != 1 || !length || length > 4224) return false;
        std::vector<char> bytes(length);
        if (std::fread(bytes.data(), 1, length, stdin) != length) return false;
        Input tokens(max_tokens);
        // Workspace text is literal. Never interpret control-token strings.
        int32_t size = llama_tokenize(vocab, bytes.data(), length, tokens.data(), max_tokens, true, false);
        if (size <= 0 || size > static_cast<int32_t>(max_tokens)) return false;
        tokens.resize(size);
        inputs.emplace_back(std::move(tokens));
    }
    return true;
}

bool infer(llama_context * ctx, llama_batch_ext * batch,
           const std::vector<Input> & inputs, std::vector<float> & output) {
    size_t start = 0;
    while (start < inputs.size()) {
        llama_batch_ext_clear(batch);
        auto memory = llama_get_memory(ctx);
        if (memory) llama_memory_clear(memory, true);
        size_t end = start;
        size_t used = 0;
        // Sequence IDs keep unrelated texts separate. Limit combined tokens
        // to one microbatch for pooled results, even with many short passages.
        const size_t ceiling = std::max<size_t>(256, inputs[start].size());
        while (end < inputs.size() && end - start < max_sequences && used + inputs[end].size() <= ceiling) {
            const auto & tokens = inputs[end];
            for (size_t i = 0; i < tokens.size(); ++i) {
                auto idx = llama_batch_ext_add_token(batch, static_cast<llama_seq_id>(end - start), tokens[i]);
                llama_pos position = static_cast<llama_pos>(i);
                if (idx < 0 || !llama_batch_ext_set_pos(batch, idx, &position) ||
                    !llama_batch_ext_set_output_embd(batch, idx, true)) return false;
            }
            used += tokens.size();
            ++end;
        }
        if (llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) return false;
        for (size_t i = start; i < end; ++i) {
            const float * row = llama_get_embeddings_seq(ctx, static_cast<llama_seq_id>(i - start));
            if (!row) return false;
            for (size_t j = 0; j < dimension; ++j) {
                if (!std::isfinite(row[j])) return false;
            }
            output.insert(output.end(), row, row + dimension);
        }
        start = end;
    }
    return true;
}

int run(const char * path) {
    // Hash the same opened file we pass to llama.cpp. Refuse symlinks, pipes
    // and any other GGUF even if a file was replaced after installation.
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0 || !valid_model(fd)) return 2;
    std::unique_ptr<FILE, decltype(&fclose)> file(fdopen(fd, "rb"), fclose);
    if (!file) return 2;
    auto model_params = llama_model_default_params();
    model_params.n_gpu_layers = 99;
    model_params.load_mode = LLAMA_LOAD_MODE_MMAP;
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file_ptr(file.get(), model_params), llama_model_free);
    if (!model || llama_model_n_embd_out(model.get()) != dimension) return 3;
    auto params = llama_context_default_params();
    params.embeddings = true;
    params.pooling_type = LLAMA_POOLING_TYPE_LAST;
    params.n_threads = params.n_threads_batch = 2;
    // Typical short queries need only a small KV cache. Allocate the
    // larger context on demand for long, fully tokenized inputs.
    params.n_ctx = params.n_batch = 1024;
    params.n_ubatch = 256;
    params.n_seq_max = max_sequences;
    params.kv_unified = true;
    std::unique_ptr<llama_context, decltype(&llama_free)> ctx(
        llama_init_from_model(model.get(), params), llama_free);
    if (!ctx || llama_pooling_type(ctx.get()) != LLAMA_POOLING_TYPE_LAST) return 3;
    std::unique_ptr<llama_batch_ext, decltype(&llama_batch_ext_free)> batch(
        llama_batch_ext_init(ctx.get()), llama_batch_ext_free);
    if (!batch) return 3;
    if (std::fwrite(&ready, sizeof(ready), 1, stdout) != 1 || std::fflush(stdout)) return 4;
    for (;;) {
        // Parent closure means EOF. A suspended or broken parent also cannot
        // strand an idle GPU context for longer than this watchdog interval.
        alarm(90);
        uint32_t count = 0;
        if (std::fread(&count, sizeof(count), 1, stdin) != 1) return std::feof(stdin) ? 0 : 4;
        if (!count || count > 32) return 4;
        std::vector<Input> inputs;
        if (!read_inputs(llama_model_get_vocab(model.get()), count, inputs)) return 4;
        const auto longest = std::max_element(inputs.begin(), inputs.end(),
            [](const Input & a, const Input & b) { return a.size() < b.size(); });
        if (longest->size() > params.n_ctx) {
            batch.reset();
            ctx.reset();
            params.n_ctx = params.n_batch = 4608;
            ctx.reset(llama_init_from_model(model.get(), params));
            if (!ctx || llama_pooling_type(ctx.get()) != LLAMA_POOLING_TYPE_LAST) return 3;
            batch.reset(llama_batch_ext_init(ctx.get()));
            if (!batch) return 3;
        }
        std::vector<float> output;
        output.reserve(count * dimension);
        if (!infer(ctx.get(), batch.get(), inputs, output)) return 5;
        if (std::fwrite(&count, sizeof(count), 1, stdout) != 1 ||
            std::fwrite(output.data(), sizeof(float), output.size(), stdout) != output.size() ||
            std::fflush(stdout)) return 4;
    }
}
} // namespace

int main(int argc, char ** argv) {
    if (argc != 2) return 1;
    alarm(165);
    llama_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
    llama_backend_init();
    int status = run(argv[1]);
    llama_backend_free();
    return status;
}
