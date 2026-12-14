"""Optional local E5 worker. Never fetch models, load custom code, or log inputs."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import resource
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TOKENIZERS_PARALLELISM"] = "false"

import numpy as np
import onnxruntime as ort
from tokenizers import Tokenizer

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / ".build/e5"
MODEL = "intfloat/multilingual-e5-small"
FILES = {
    "model.onnx": "ca456c06b3a9505ddfd9131408916dd79290368331e7d76bb621f1cba6bc8665",
    "tokenizer.json": "0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39",
}


def verify():
    for name, digest in FILES.items():
        with (DATA / name).open("rb") as stream:
            actual = hashlib.file_digest(stream, "sha256").hexdigest()
        if actual != digest:
            raise SystemExit(f"Invalid {name}. Run scripts/embeddings/prepare-e5.sh.")


class Encoder:
    def __init__(self, coreml=False):
        self.tokenizer = Tokenizer.from_file(str(DATA / "tokenizer.json"))
        self.tokenizer.enable_padding(pad_id=self.tokenizer.token_to_id("<pad>"), pad_token="<pad>")
        self.tokenizer.enable_truncation(max_length=512)
        options = ort.SessionOptions()
        options.intra_op_num_threads = 2
        options.inter_op_num_threads = 1
        options.add_session_config_entry("session.intra_op.allow_spinning", "0")
        providers = ["CPUExecutionProvider"]
        if coreml:
            if "CoreMLExecutionProvider" not in ort.get_available_providers():
                raise SystemExit("This ONNX Runtime wheel lacks Core ML support.")
            providers.insert(0, ("CoreMLExecutionProvider", {
                "ModelFormat": "MLProgram", "MLComputeUnits": "ALL", "RequireStaticInputShapes": "0"
            }))
        self.session = ort.InferenceSession(str(DATA / "model.onnx"), sess_options=options, providers=providers)
        if coreml and "CoreMLExecutionProvider" not in self.session.get_providers():
            raise SystemExit("Unable to initialize the Core ML execution provider.")
        self.tokens = 0

    def encode(self, texts):
        # Bound attention memory for long sequences. Preserve the request order.
        vectors = []
        for start in range(0, len(texts), 8):
            rows = self.tokenizer.encode_batch(texts[start:start + 8])
            mask = np.asarray([row.attention_mask for row in rows], dtype=np.int64)
            inputs = {
                "input_ids": np.asarray([row.ids for row in rows], dtype=np.int64),
                "token_type_ids": np.asarray([row.type_ids for row in rows], dtype=np.int64),
                "attention_mask": mask,
            }
            states = self.session.run(["last_hidden_state"], inputs)[0]
            weights = mask[:, :, None].astype(np.float32)
            mean = np.sum(states * weights, axis=1) / weights.sum(axis=1)
            norms = np.linalg.norm(mean, axis=1, keepdims=True)
            if mean.shape != (len(rows), 384) or not np.isfinite(norms).all() or (norms <= 0).any():
                raise ValueError("Invalid vector")
            vectors.extend((mean / norms).tolist())
            self.tokens += int(mask.sum())
        return vectors


class Request(BaseHTTPRequestHandler):
    timeout = 10

    def log_message(self, *args):
        pass

    def respond(self, status, payload):
        body = json.dumps(payload, allow_nan=False, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        # Only native loopback clients. No browser origins or proxy forwarding.
        host = f"127.0.0.1:{self.server.server_port}"
        if (self.headers.get("Host") != host or "Origin" in self.headers
                or "Transfer-Encoding" in self.headers or "Authorization" in self.headers):
            return self.respond(403, {})
        if self.server.evaluating and self.path == "/redirect/v1/embeddings":
            self.send_response(307)
            self.send_header("Location", f"http://{host}/v1/embeddings")
            self.end_headers()
            return
        if self.path != "/v1/embeddings":
            return self.respond(404, {})
        try:
            lengths = self.headers.get_all("Content-Length", [])
            if (len(lengths) != 1 or not 0 < int(lengths[0]) <= 1_048_576
                    or self.headers.get_content_type() != "application/json"):
                return self.respond(400, {})
            data = json.loads(self.rfile.read(int(lengths[0])))
            if (not isinstance(data, dict) or data.get("model") != MODEL
                    or data.get("encoding_format", "float") != "float"):
                return self.respond(400, {})
            texts = data.get("input")
            if (not isinstance(texts, list) or not 1 <= len(texts) <= 32
                    or any(not isinstance(t, str) or len(t.encode()) > 4105
                           or not t.startswith(("query: ", "passage: "))
                           or not t.split(": ", 1)[1].strip() for t in texts)):
                return self.respond(400, {})
        except (TypeError, ValueError, RecursionError):
            return self.respond(400, {})
        encoder = self.server.encoder
        before = encoder.tokens
        try:
            result = encoder.encode(texts)
        except Exception:
            return self.respond(500, {})
        count = encoder.tokens - before
        self.respond(200, {
            "object": "list", "model": MODEL,
            "data": [{"object": "embedding", "index": i, "embedding": v} for i, v in enumerate(result)],
            "usage": {"prompt_tokens": count, "total_tokens": count},
        })


class LocalServer(HTTPServer):
    def handle_error(self, *args):
        # A disconnected client must not spill a traceback or body to logs.
        pass


def evaluate(server, mode, holdout, briefings):
    fixture = "holdout.json" if holdout else "relevance.json"
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        runner = Path(os.environ["TMPDIR"]) / "MacOS/briefings" if briefings else DATA / "benchmark"
        subprocess.run([str(runner), str(server.server_port),
                        str(ROOT / "scripts/embeddings" / fixture), mode], check=True)
    finally:
        server.shutdown()
        thread.join()
    print(f"E5 input tokens including prefixes and special tokens {server.encoder.tokens}")
    for label, process in [("Server", resource.RUSAGE_SELF), ("Swift", resource.RUSAGE_CHILDREN)]:
        usage = resource.getrusage(process)
        print(f"{label} peak RSS {usage.ru_maxrss / 2**20:.1f} MiB, CPU {usage.ru_utime + usage.ru_stime:.2f} s")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--evaluate", action="store_true", help="Run the isolated Swift benchmark and exit")
    parser.add_argument("--coreml", action="store_true", help="Compare the experimental Core ML provider in evaluation")
    parser.add_argument("--throughput", action="store_true", help="Measure 10,000 synthetic passages in evaluation")
    parser.add_argument("--holdout", action="store_true", help="Evaluate separately authored paraphrases")
    parser.add_argument("--briefings", action="store_true", help="Run the full retrieval study in scripts/memory")
    args = parser.parse_args()
    if args.briefings and (not args.evaluate or args.throughput):
        parser.error("The briefing study requires evaluation without --throughput.")
    if not 1 <= args.port <= 65535 or ((args.coreml or args.throughput or args.holdout) and not args.evaluate):
        parser.error("Check port range. Benchmark options require --evaluate.")
    if args.throughput and (args.coreml or args.holdout):
        parser.error("Use --throughput by itself.")
    start = time.perf_counter()
    verify()
    with LocalServer(("127.0.0.1", 0 if args.evaluate else args.port), Request) as server:
        server.evaluating = args.evaluate
        server.encoder = Encoder(coreml=args.coreml)
        elapsed = time.perf_counter() - start
        print(f"E5 verified and loaded in {elapsed:.2f} s using {server.encoder.session.get_providers()}", flush=True)
        if args.evaluate:
            mode = "throughput" if args.throughput else "coreml" if args.coreml else "quality"
            evaluate(server, mode, args.holdout, args.briefings)
        else:
            print(f"Listening at http://127.0.0.1:{server.server_port}/v1. Press Control-C to stop.", flush=True)
            try:
                server.serve_forever()
            except KeyboardInterrupt:
                pass


if __name__ == "__main__":
    main()
