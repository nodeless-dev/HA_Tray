#!/usr/bin/env python3
"""Run local WebSocket integration checks without Home Assistant credentials."""
import concurrent.futures
import contextlib
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
TESTS = ROOT / "Tests" / "Performance"
CORE = sorted((ROOT / "Sources" / "HomeAssistantCore").glob("*.swift"))
CASES = {
    "transport": "NetworkTransportIntegrationProbe.swift",
    "stream": "WebSocketMemoryProbe.swift",
    "burst": "WebSocketBurstProbe.swift",
    "registry": "RegistryProbe.swift",
    "auth": "AuthRejectionProbe.swift",
}


def compile_probe(name, source, directory):
    target = directory / name
    command = ["swiftc", "-swift-version", "6", "-O", "-parse-as-library", *map(str, CORE), str(TESTS / source), "-o", str(target)]
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=120)
    if result.returncode:
        raise RuntimeError(f"Compilation {name} failed:\n{result.stderr}")
    return target


@contextlib.contextmanager
def server(*options):
    process = subprocess.Popen(
        [sys.executable, str(TESTS / "websocket_server.py"), "0", *map(str, options)],
        cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    try:
        line = process.stdout.readline()
        match = re.fullmatch(r"Listening on 127\.0\.0\.1:(\d+)\s*", line)
        if not match:
            raise RuntimeError(f"Mock server failed to start: {line.strip()}")
        yield int(match.group(1))
    finally:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        process.stdout.close()


def run_probe(binary, *arguments, extra_env=None):
    env = dict(os.environ, HA_PROBE_NO_WAIT="1")
    env.update(extra_env or {})
    result = subprocess.run([str(binary), *map(str, arguments)], cwd=ROOT, env=env,
                            capture_output=True, text=True, timeout=30)
    if result.returncode:
        raise RuntimeError(f"{binary.name} {' '.join(map(str, arguments))} failed:\n{result.stdout}{result.stderr}")
    print(result.stdout.strip(), flush=True)


def main():
    with tempfile.TemporaryDirectory(prefix="ha-tray-integration-") as tmp:
        directory = Path(tmp)
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            futures = {name: pool.submit(compile_probe, name, source, directory) for name, source in CASES.items()}
            probes = {name: future.result() for name, future in futures.items()}
        for mode, options, count in [
            ("handshake", (), 20), ("cancel", ("--stall",), 20),
            ("timeout", ("--stall",), 20), ("ping", ("--ping",), 20),
            ("oversize", ("--oversize",), 5), ("auth-invalid", ("--auth-invalid",), 20),
            ("race", (), 1000),
        ]:
            with server(*options) as port:
                run_probe(probes["transport"], port, count, mode)
        with server() as port:
            run_probe(probes["stream"], port, 100)
        with server("--expect-path", "/ha-prefix/api/websocket") as port:
            run_probe(probes["stream"], port, 20, extra_env={"HA_PROBE_BASE_PATH": "/ha-prefix"})
        with server("--expect-path", "/ha-prefix/api/websocket") as port:
            run_probe(probes["transport"], port, 20, "handshake", extra_env={"HA_PROBE_BASE_PATH": "/ha-prefix"})
        with server("--fragmented", "--burst") as port:
            run_probe(probes["burst"], port)
        with server("--registry") as port:
            run_probe(probes["registry"], port)
        with server("--auth-invalid") as port:
            run_probe(probes["auth"], port)
        with server() as target, server("--redirect", target) as redirect:
            run_probe(probes["stream"], redirect, 5)
        with server("--stall-first") as port:
            run_probe(probes["stream"], port, 1)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        sys.exit(1)
