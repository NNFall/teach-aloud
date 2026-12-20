import base64
import hashlib
import json
import secrets
import socket
import ssl
import struct
import time
from urllib.parse import quote


HOST = "api.openai.com"
GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
MAX_MESSAGE = 1_000_000


class RealtimeError(Exception):
    def __init__(self, status=None):
        self.status = status
        super().__init__("OpenAI Realtime connection failed")


class RealtimeSocket:
    """A bounded TLS WebSocket client for the OpenAI Realtime JSON event stream."""

    def __init__(self, key, model, timeout):
        self.deadline = time.monotonic() + timeout
        host_socket = socket.create_connection((HOST, 443), timeout=timeout)
        try:
            self.socket = ssl.create_default_context().wrap_socket(host_socket, server_hostname=HOST)
        except Exception:
            host_socket.close()
            raise
        self.reader = self.socket.makefile("rb")
        try:
            self._upgrade(key, model)
        except Exception:
            self.close()
            raise

    def close(self):
        self.reader.close()
        self.socket.close()

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def _time_left(self):
        remaining = self.deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError
        self.socket.settimeout(remaining)

    def _upgrade(self, key, model):
        nonce = base64.b64encode(secrets.token_bytes(16))
        accept = base64.b64encode(hashlib.sha1(nonce + GUID, usedforsecurity=False).digest())
        path = "/v1/realtime?model=" + quote(model, safe="")
        request = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {HOST}\r\n"
            f"Authorization: Bearer {key}\r\n"
            "Connection: Upgrade\r\n"
            "Upgrade: websocket\r\n"
            f"Sec-WebSocket-Key: {nonce.decode('ascii')}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self._time_left()
        self.socket.sendall(request.encode("ascii"))
        status = self.reader.readline(4096).split(None, 2)
        if len(status) < 2 or not status[1].isdigit():
            raise RealtimeError()
        if status[1] != b"101":
            raise RealtimeError(int(status[1]))
        accepted = False
        for _ in range(64):
            self._time_left()
            line = self.reader.readline(4096)
            if line == b"\r\n":
                break
            name, _, value = line.partition(b":")
            if name.lower() == b"sec-websocket-accept" and value.strip() == accept:
                accepted = True
        else:
            raise RealtimeError()
        if not accepted:
            raise RealtimeError()

    def _read(self, size):
        self._time_left()
        data = self.reader.read(size)
        if len(data) != size:
            raise RealtimeError()
        return data

    def _send_frame(self, opcode, data):
        size = len(data)
        if size < 126:
            header = bytes((0x80 | opcode, 0x80 | size))
        elif size <= 65535:
            header = bytes((0x80 | opcode, 0x80 | 126)) + struct.pack("!H", size)
        else:
            header = bytes((0x80 | opcode, 0x80 | 127)) + struct.pack("!Q", size)
        mask = secrets.token_bytes(4)
        masked = bytes(value ^ mask[i % 4] for i, value in enumerate(data))
        self._time_left()
        self.socket.sendall(header + mask + masked)

    def send(self, event):
        self._send_frame(1, json.dumps(event).encode("utf-8"))

    def receive(self):
        message = bytearray()
        started = False
        while True:
            first, second = self._read(2)
            final, opcode, size = bool(first & 0x80), first & 0x0F, second & 0x7F
            if first & 0x70 or second & 0x80:
                raise RealtimeError()
            if size == 126:
                size = struct.unpack("!H", self._read(2))[0]
            elif size == 127:
                size = struct.unpack("!Q", self._read(8))[0]
            if len(message) + size > MAX_MESSAGE:
                raise RealtimeError()
            data = self._read(size)
            if opcode == 9:
                self._send_frame(10, data)
                continue
            if opcode == 10:
                continue
            if opcode not in (0, 1) or (opcode == 0) != started:
                raise RealtimeError()
            started = True
            message.extend(data)
            if final:
                return json.loads(message)
