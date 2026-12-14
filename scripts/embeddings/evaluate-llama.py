"""Exercise a user-supplied llama-server in an isolated, temporary directory."""

import argparse
import hashlib
from http.client import HTTPConnection
import os
from pathlib import Path
import re
import resource
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
SHA256 = "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439"


def port_for(process, log):
    # Read the assigned ephemeral port from this process. Never discover or
    # probe a service that was already listening on the Mac.
    deadline = time.monotonic() + 90
    while process.poll() is None and time.monotonic() < deadline:
        text = log.read_text(errors="replace")
        match = re.search(r"listening on http://127\.0\.0\.1:(\d+)", text)
        if match and process.poll() is None:
            return match.group(1)
        time.sleep(0.05)
    raise SystemExit("llama-server did not report a loopback port. Check the build and model.")


def report_tokens(port):
    connection = HTTPConnection("127.0.0.1", int(port), timeout=5)
    try:
        connection.request("GET", "/metrics")
        response = connection.getresponse()
        text = response.read(262144).decode(errors="replace")
        prompt = re.search(r"^llamacpp:prompt_tokens_total\s+([\d.]+)", text, re.MULTILINE)
        if response.status == 200 and prompt and float(prompt[1]) > 0:
            print(f"llama.cpp prompt tokens {prompt[1]}")
        else:
            print("The server reported no encoder token total.")
    finally:
        connection.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, help="Path to a trusted llama-server executable")
    parser.add_argument("model", type=Path, help="Path to the pinned official Qwen3 0.6B Q8_0 GGUF")
    parser.add_argument("--holdout", action="store_true")
    parser.add_argument("--briefings", action="store_true", help="Run the full retrieval study in scripts/memory")
    args = parser.parse_args()
    exe = args.executable.resolve(strict=True)
    model = args.model.resolve(strict=True)
    with model.open("rb") as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
        if digest.hexdigest() != SHA256:
            raise SystemExit("Unexpected weights. See docs/Embeddings.md for the tested model.")
    command = [
        str(exe), "--host", "127.0.0.1", "--port", "0", "--no-ui", "--offline", "--metrics",
        "--cors-origins", "localhost", "--no-cors-credentials",
        "--model", str(model), "--alias", "qwen3-embedding-0.6b-q8_0",
        "--embedding", "--pooling", "last", "--parallel", "1",
        "--batch-size", "2048", "--ubatch-size", "2048", "--ctx-size", "4096",
        "--threads", "2", "--threads-batch", "2", "--verbosity", "4",
    ]
    with tempfile.TemporaryDirectory(dir=os.environ["TMPDIR"]) as folder:
        env = {"PATH": "/usr/bin:/bin", "HOME": folder, "TMPDIR": folder}
        log = Path(folder, "server.log")
        with log.open("wb") as output:
            start = time.monotonic()
            process = subprocess.Popen(command, cwd=folder, env=env, stdout=output, stderr=output)
            try:
                port = port_for(process, log)
                elapsed = time.monotonic() - start
                print(f"llama-server ready on a temporary loopback port in {elapsed:.2f} s", flush=True)
                for line in log.read_text(errors="replace").splitlines():
                    if "offloaded" in line or "using device" in line:
                        print(line, flush=True)
                fixture = "holdout.json" if args.holdout else "relevance.json"
                runner = Path(os.environ["TMPDIR"]) / "MacOS/briefings" if args.briefings else ROOT / ".build/e5/benchmark"
                subprocess.run([str(runner), port,
                                str(ROOT / "scripts/embeddings" / fixture), "llama"], check=True)
                if process.poll() is None:
                    report_tokens(port)
            finally:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    print(f"Child peak RSS {usage.ru_maxrss / 2**20:.1f} MiB, child CPU {usage.ru_utime + usage.ru_stime:.2f} s")


if __name__ == "__main__":
    main()
