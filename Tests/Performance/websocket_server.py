#!/usr/bin/env python3
"""Local Home Assistant WebSocket stub for the memory probe."""
import asyncio
import base64
import hashlib
import json
import ssl
import sys

connection_count = 0


async def send_message(writer, message):
    data = json.dumps(message).encode()
    if "--fragmented" in sys.argv and len(data) > 1:
        chunks = [data[index:index + 100] for index in range(0, len(data), 100)]
        if len(chunks) == 1:
            midpoint = len(data) // 2
            chunks = [data[:midpoint], data[midpoint:]]
        for index, chunk in enumerate(chunks):
            opcode = 1 if index == 0 else 0
            final = 0x80 if index == len(chunks) - 1 else 0
            writer.write(bytes((final | opcode, len(chunk))) + chunk)
        await writer.drain()
        return
    if len(data) < 126:
        header = bytes((0x81, len(data)))
    elif len(data) < 65536:
        header = bytes((0x81, 126)) + len(data).to_bytes(2, "big")
    else:
        header = bytes((0x81, 127)) + len(data).to_bytes(8, "big")
    writer.write(header + data)
    await writer.drain()


async def read_frame(reader):
    header, length = await reader.readexactly(2)
    size = length & 127
    if size == 126:
        size = int.from_bytes(await reader.readexactly(2), "big")
    elif size == 127:
        size = int.from_bytes(await reader.readexactly(8), "big")
    mask = await reader.readexactly(4) if length & 128 else bytes(4)
    data = await reader.readexactly(size)
    return header & 15, bytes(value ^ mask[index % 4] for index, value in enumerate(data))


async def read_message(reader):
    _, payload = await read_frame(reader)
    return payload


async def handle(reader, writer):
    global connection_count
    connection_count += 1
    this_connection = connection_count
    try:
        request = await reader.readuntil(b"\r\n\r\n")
        if "--expect-path" in sys.argv:
            expected = sys.argv[sys.argv.index("--expect-path") + 1].encode()
            if request.split(b"\r\n", 1)[0].split(b" ")[1] != expected:
                return
        if "--redirect" in sys.argv:
            target = int(sys.argv[sys.argv.index("--redirect") + 1])
            location = f"ws://127.0.0.1:{target}/api/websocket".encode()
            writer.write(b"HTTP/1.1 302 Found\r\nLocation: " + location +
                         b"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            await writer.drain()
            return
        headers = dict(line.split(b":", 1) for line in request.split(b"\r\n")[1:] if b":" in line)
        key = next(value.strip() for name, value in headers.items() if name.lower() == b"sec-websocket-key")
        accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
        writer.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                     b"Connection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
        await writer.drain()
        if "--stall-first" in sys.argv and this_connection == 1:
            await reader.read()
            return
        await send_message(writer, {"type": "auth_required"})
        if "--stall" in sys.argv:
            await reader.read()
            return
        auth = json.loads(await read_message(reader))
        if "--auth-invalid" in sys.argv or auth != {"type": "auth", "access_token": "performance-test"}:
            await send_message(writer, {"type": "auth_invalid"})
            return
        await send_message(writer, {"type": "auth_ok"})
        if "--registry" in sys.argv:
            commands = [json.loads(await read_message(reader)) for _ in range(3)]
            expected = {1: "config/area_registry/list", 2: "config/device_registry/list", 3: "config/entity_registry/list"}
            if {item.get("id"): item.get("type") for item in commands} != expected:
                return
            results = {
                1: [{"area_id": "test_area", "name": "Test"}],
                2: [{"id": "test_device", "area_id": "test_area"}],
                3: [{"entity_id": "light.performance_test", "device_id": "test_device", "area_id": None}],
            }
            for identifier in (3, 1, 2):
                await send_message(writer, {"id": identifier, "type": "result", "success": True, "result": results[identifier]})
            return
        subscription = json.loads(await read_message(reader))
        if subscription != {
            "type": "subscribe_trigger", "id": 1,
            "trigger": {"platform": "state", "entity_id": ["light.performance_test"]},
        }:
            return
        await send_message(writer, {"id": 1, "type": "result", "success": True, "result": None})
        if "--oversize" in sys.argv:
            payload = bytes(1_048_577)
            writer.write(bytes((0x82, 127)) + len(payload).to_bytes(8, "big") + payload)
            await writer.drain()
            await asyncio.sleep(0.1)
            return
        if "--ping" in sys.argv:
            opcode, payload = await read_frame(reader)
            if opcode == 9 and len(payload) < 126:
                writer.write(bytes((0x8a, len(payload))) + payload)
                await writer.drain()
                if "--report" in sys.argv:
                    print("PING_OK", flush=True)
                await asyncio.sleep(0.05)
            return
        if "--burst" in sys.argv:
            for index in range(200):
                await send_message(writer, {
                    "type": "event",
                    "event": {"variables": {"trigger": {"to_state": {
                        "entity_id": "light.performance_test", "state": str(index), "attributes": {}
                    }}}}
                })
            await asyncio.sleep(2)
    finally:
        writer.close()
        await writer.wait_closed()


async def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 18766
    context = None
    if "--tls" in sys.argv:
        index = sys.argv.index("--tls")
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(sys.argv[index + 1], sys.argv[index + 2])
    server = await asyncio.start_server(handle, "127.0.0.1", port, ssl=context)
    print(f"Listening on 127.0.0.1:{server.sockets[0].getsockname()[1]}", flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
