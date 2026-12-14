// Standalone study helper. Reads the verified, already open GGUF descriptor
// inherited from token_counts.py. Does not run inference or load plugins.
#include "llama.h"
#include <unistd.h>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <vector>

namespace {
int count(FILE * file) {
    auto params = llama_model_default_params();
    params.n_gpu_layers = 0;
    params.vocab_only = true;
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file_ptr(file, params), llama_model_free);
    if (!model) return 2;
    const llama_vocab * vocab = llama_model_get_vocab(model.get());
    if (!vocab) return 2;
    // A frame is at most a 1 MiB literal payload. No inserted beginning or
    // ending token. The wire format and the study target are little endian.
    for (;;) {
        alarm(120);
        uint32_t length = 0;
        size_t bytes = std::fread(&length, 1, 4, stdin);
        if (bytes == 0 && std::feof(stdin)) return 0;
        if (bytes != 4 || length > 1024 * 1024) return 3;
        std::vector<char> text(length);
        if (length && std::fread(text.data(), 1, length, stdin) != length) return 3;
        std::vector<llama_token> tokens(length + 16);
        int32_t n = length ? llama_tokenize(vocab, text.data(), length, tokens.data(),
                                             tokens.size(), false, false) : 0;
        if (n < 0 || (length && n == 0)) return 4;
        if (std::fwrite(&n, sizeof(n), 1, stdout) != 1 || std::fflush(stdout)) return 5;
    }
}
} // namespace

int main(int argc, char ** argv) {
    if (argc != 2) return 1;
    int fd;
    if (std::sscanf(argv[1], "%d", &fd) != 1 || fd < 3) return 1;
    std::unique_ptr<FILE, decltype(&fclose)> file(fdopen(fd, "rb"), fclose);
    if (!file) return 1;
    alarm(120);
    llama_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
    llama_backend_init();
    int result = count(file.get());
    llama_backend_free();
    return result;
}
