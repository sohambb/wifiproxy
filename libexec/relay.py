#!/usr/bin/env python3
"""Transparent relay: forwards TCP that nftables redirected here to an HTTP proxy.

Port 12345: any TCP, tunnelled with HTTP CONNECT.
Port 12380: plain HTTP (port 80), forwarded as an ordinary proxy request, because
            many proxies refuse CONNECT to port 80.

The upstream proxy is read from /run/wifiproxy/relay.json on every new connection,
so changing profiles never requires restarting this process.
"""
import asyncio
import json
import socket
import struct
import syslog

CONFIG = "/run/wifiproxy/relay.json"
LISTEN = "127.0.0.1"
PORT_CONNECT = 12345
PORT_HTTP = 12380
SO_ORIGINAL_DST = 80          # from <linux/netfilter_ipv4.h>
MAX_HEAD = 64 * 1024
BUF = 64 * 1024


def log(msg):
    syslog.syslog(syslog.LOG_WARNING, msg)


def upstream():
    with open(CONFIG) as f:
        c = json.load(f)
    return c["host"], int(c["port"])


def original_dst(writer):
    sock = writer.get_extra_info("socket")
    raw = sock.getsockopt(socket.SOL_IP, SO_ORIGINAL_DST, 16)
    port, addr = struct.unpack("!2xH4s8x", raw)
    return socket.inet_ntoa(addr), port


async def pipe(reader, writer):
    try:
        while data := await reader.read(BUF):
            writer.write(data)
            await writer.drain()
    except (ConnectionError, asyncio.IncompleteReadError, OSError):
        pass
    finally:
        try:
            if writer.can_write_eof():
                writer.write_eof()
        except OSError:
            pass


async def splice(cr, cw, ur, uw):
    await asyncio.gather(pipe(cr, uw), pipe(ur, cw))


def close(*writers):
    for w in writers:
        try:
            w.close()
        except OSError:
            pass


async def handle_connect(cr, cw):
    uw = None
    try:
        ip, port = original_dst(cw)
        host, pport = upstream()
        ur, uw = await asyncio.wait_for(asyncio.open_connection(host, pport), 15)
        uw.write(f"CONNECT {ip}:{port} HTTP/1.1\r\nHost: {ip}:{port}\r\n\r\n".encode())
        await uw.drain()
        head = await asyncio.wait_for(ur.readuntil(b"\r\n\r\n"), 20)
        status = head.split(b"\r\n", 1)[0].split()
        if len(status) < 2 or status[1] != b"200":
            return
        await splice(cr, cw, ur, uw)
    except Exception as e:  # never let one connection take the relay down
        log(f"connect {type(e).__name__}: {e}")
    finally:
        close(cw, *(w for w in [uw] if w))


def rewrite_head(head):
    """Turn 'GET /path HTTP/1.1' into 'GET http://host/path HTTP/1.1'."""
    lines = head.split(b"\r\n")
    parts = lines[0].split(b" ")
    if len(parts) != 3 or parts[1].startswith(b"http://"):
        return head, None
    host = None
    length = 0
    for line in lines[1:]:
        k, _, v = line.partition(b":")
        k = k.strip().lower()
        if k == b"host":
            host = v.strip()
        elif k == b"content-length":
            length = int(v.strip() or 0)
        elif k == b"transfer-encoding":
            length = None        # chunked: can't find the next request
    if host is None:
        return head, None
    parts[1] = b"http://" + host + parts[1]
    lines[0] = b" ".join(parts)
    return b"\r\n".join(lines), length


async def forward_requests(cr, uw):
    """Rewrite each request line, then pass the body through unchanged."""
    try:
        while True:
            head = await cr.readuntil(b"\r\n\r\n")
            head, length = rewrite_head(head)
            uw.write(head)
            await uw.drain()
            if length is None:          # unknown body framing: stop parsing
                break
            if length:
                uw.write(await cr.readexactly(length))
                await uw.drain()
    except asyncio.IncompleteReadError as e:
        if e.partial:
            uw.write(e.partial)
        return
    except (asyncio.LimitOverrunError, ValueError, ConnectionError, OSError):
        pass
    await pipe(cr, uw)                  # fall back to raw passthrough


async def handle_http(cr, cw):
    uw = None
    try:
        host, pport = upstream()
        ur, uw = await asyncio.wait_for(asyncio.open_connection(host, pport), 15)
        await asyncio.gather(forward_requests(cr, uw), pipe(ur, cw))
    except Exception as e:
        log(f"http {type(e).__name__}: {e}")
    finally:
        close(cw, *(w for w in [uw] if w))


async def main():
    syslog.openlog("wifiproxy-relay")
    a = await asyncio.start_server(handle_connect, LISTEN, PORT_CONNECT, limit=MAX_HEAD)
    b = await asyncio.start_server(handle_http, LISTEN, PORT_HTTP, limit=MAX_HEAD)
    async with a, b:
        await asyncio.gather(a.serve_forever(), b.serve_forever())


if __name__ == "__main__":
    asyncio.run(main())
