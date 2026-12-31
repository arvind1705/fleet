"""Single Metal worker, OpenAI chat completions for the local prose writer."""

import asyncio
import hmac
import json
import re
import secrets
import time
from contextlib import asynccontextmanager, suppress
from pathlib import Path

import uvicorn
from jinja2 import TemplateError
from jinja2.sandbox import ImmutableSandboxedEnvironment
from starlette.applications import Starlette
from starlette.responses import JSONResponse, StreamingResponse
from starlette.routing import Route
from tokenizers import Tokenizer

ROOT = Path(__file__).resolve().parent
MODELS = Path.home() / "dev/lfm3-metal/models"
MODEL = "lfm3-1.7b"
KEY = (ROOT / "api-key").read_text().strip()
if len(KEY) < 32:
    raise RuntimeError("Missing or incomplete LFM3 API key")
tok = Tokenizer.from_file(str(MODELS / "LFM3-1.7B/tokenizer.json"))
eos = tok.token_to_id("<|im_end|>")
env = ImmutableSandboxedEnvironment(trim_blocks=True, lstrip_blocks=True)
env.filters["tojson"] = lambda x: json.dumps(x, ensure_ascii=False)
template = env.from_string(
    re.sub(r"{%- (?:end)?generation -%}", "", (ROOT / "lfm.jinja").read_text())
)
lock = asyncio.Lock()
worker = None
last = 0


async def unload():
    global worker
    if worker and worker.returncode is None:
        with suppress(ProcessLookupError):
            worker.kill()
        await worker.wait()
    worker = None


async def expire():
    while True:
        await asyncio.sleep(10)
        if worker and not lock.locked() and time.monotonic() - last >= 600:
            async with lock:
                await unload()


@asynccontextmanager
async def lifespan(app):
    timer = asyncio.create_task(expire())
    try:
        yield
    finally:
        timer.cancel()
        await unload()


async def generate(ids, n, temp, k, seed):
    global worker, last
    async with lock:
        try:
            if worker is None or worker.returncode is not None:
                worker = await asyncio.create_subprocess_exec(
                    ROOT / "worker",
                    MODELS / "LFM3-1.7B-QAD-Q4_0.bin",
                    MODELS / "LFM3-1.7B-DFlash2-Q4_0.bin",
                    stdin=asyncio.subprocess.PIPE,
                    stdout=asyncio.subprocess.PIPE,
                )
            worker.stdin.write(
                (
                    " ".join(map(str, [n, eos, len(ids), temp, k, seed, *ids])) + "\n"
                ).encode()
            )
            await worker.stdin.drain()
            out = []
            while True:
                line = await worker.stdout.readline()
                if line.startswith(b"done "):
                    break
                if not line:
                    raise RuntimeError("Metal worker stopped")
                out.append(int(line))
            last = time.monotonic()
            return out
        except BaseException:
            await unload()
            raise


def parse(text, schemas):
    calls = []

    def extract(m):
        name, body = m.groups()
        props = schemas[name]["parameters"].get("properties", {})
        args = {}

        def field(p):
            key, value = p.groups()
            if key in args:
                raise ValueError()
            args[key] = (
                value.strip()
                if props.get(key, {}).get("type", "string") == "string"
                else json.loads(value)
            )
            return ""

        if re.sub(
            r"<parameter=([\w.-]+)>(.*?)</parameter>", field, body, flags=re.DOTALL
        ).strip():
            raise ValueError()
        calls.append(
            {
                "id": "call_" + secrets.token_hex(10),
                "type": "function",
                "function": {
                    "name": name,
                    "arguments": json.dumps(args, ensure_ascii=False),
                },
            }
        )
        return ""

    if schemas:
        text = re.sub(
            r"<tool_call>\s*<function=([\w.-]+)>(.*?)</function>\s*</tool_call>",
            extract,
            text,
            flags=re.DOTALL,
        )
        if "<tool_call>" in text:
            raise ValueError()
    return text.strip(), calls


def error(msg, status=400):
    return JSONResponse(
        {
            "error": {
                "message": msg,
                "type": "invalid_request_error" if status < 500 else "server_error",
            }
        },
        status_code=status,
    )


async def api(req):
    if req.url.path == "/health":
        return JSONResponse(
            {
                "status": "ok",
                "model": MODEL,
                "loaded": worker is not None and worker.returncode is None,
            }
        )
    if not hmac.compare_digest(
        req.headers.get("authorization", "").encode(), ("Bearer " + KEY).encode()
    ):
        return error("Invalid API key", 401)
    if req.method == "GET":
        return JSONResponse(
            {
                "object": "list",
                "data": [
                    {"id": MODEL, "object": "model", "created": 0, "owned_by": "local"}
                ],
            }
        )
    try:
        body = bytearray()
        async for part in req.stream():
            body.extend(part)
            if len(body) > 1048576:
                return error("Payload too large", 413)
        d = json.loads(body)
        if d["model"] != MODEL:
            return error("Unknown model", 404)
        messages = d["messages"]
        if not messages or not isinstance(messages, list) or d.get("n", 1) != 1:
            raise ValueError()
        for msg in messages:
            if msg["role"] not in ("system", "assistant", "user", "tool"):
                raise ValueError()
            for call in msg.get("tool_calls") or []:
                fn = call["function"]
                if isinstance(fn.get("arguments"), str):
                    fn["arguments"] = json.loads(fn["arguments"])
        choice = d.get("tool_choice", "auto")
        tools = [] if choice == "none" else d.get("tools") or []
        schemas = {t["function"]["name"]: t["function"] for t in tools}
        forced = choice["function"]["name"] if isinstance(choice, dict) else None
        if choice == "required" and len(schemas) == 1:
            forced = next(iter(schemas))
        if forced and (forced not in schemas or not re.fullmatch(r"[\w.-]+", forced)):
            raise ValueError()
        prefix = (
            f"<tool_call>\n<function={forced}>\n"
            if forced
            else ("<tool_call>\n" if choice == "required" else "")
        )
        think = (
            bool((d.get("chat_template_kwargs") or {}).get("enable_thinking", False))
            and not prefix
        )
        text = template.render(
            messages=messages,
            tools=tools,
            enable_thinking=think,
            add_generation_prompt=True,
            bos_token="<|startoftext|>",
        )
        ids = tok.encode(text + prefix, add_special_tokens=False).ids
        n = int(
            d.get("max_completion_tokens")
            or d.get("max_tokens")
            or min(2048, 32768 - len(ids))
        )
        if not 1 <= n <= 32768 - len(ids):
            return error(
                f"Context limit 32768 tokens, prompt {len(ids)}, requested output {n}"
            )
        temp = float(d.get("temperature", 0))
        k = int(d.get("top_k", 50))
        seed = int(d.get("seed") or secrets.randbits(31))
        if not 0 <= temp <= 2 or not 1 <= k <= 64 or not 0 <= seed < 2**32:
            raise ValueError()
    except (
        ValueError,
        TypeError,
        KeyError,
        AttributeError,
        OverflowError,
        TemplateError,
    ):
        return error("Invalid chat request")
    try:
        out = await asyncio.wait_for(generate(ids, n, temp, k, seed), timeout=180)
    except (OSError, RuntimeError, ValueError):
        return error("Metal inference failed or timed out", 503)
    raw = tok.decode([t for t in out if t != eos], skip_special_tokens=False)
    if think:
        raw = "<think>" + raw
    raw = raw.split("</think>")[-1].split("<think>")[0]
    finish = "stop" if out and out[-1] == eos else "length"
    try:
        content, calls = parse(prefix + raw, schemas)
        if forced and (len(calls) != 1 or calls[0]["function"]["name"] != forced):
            raise ValueError()
    except (ValueError, KeyError, TypeError):
        return error("Incomplete or invalid generated tool call", 502)
    message = {"role": "assistant", "content": content or None}
    if calls:
        message["tool_calls"] = calls
        finish = "tool_calls"
    usage = {
        "prompt_tokens": len(ids),
        "completion_tokens": len(out),
        "total_tokens": len(ids) + len(out),
    }
    meta = {
        "id": "chatcmpl-" + secrets.token_hex(12),
        "created": int(time.time()),
        "model": MODEL,
    }
    if not d.get("stream"):
        return JSONResponse(
            dict(
                **meta,
                object="chat.completion",
                usage=usage,
                choices=[{"index": 0, "message": message, "finish_reason": finish}],
            )
        )

    async def chunks():
        for idx, call in enumerate(calls):
            call["index"] = idx
        for delta, reason in [(message, None), ({}, finish)]:
            pkt = dict(
                **meta,
                object="chat.completion.chunk",
                choices=[{"index": 0, "delta": delta, "finish_reason": reason}],
            )
            yield "data: " + json.dumps(pkt) + "\n\n"
        if (d.get("stream_options") or {}).get("include_usage"):
            yield (
                "data: "
                + json.dumps(
                    dict(
                        **meta, object="chat.completion.chunk", choices=[], usage=usage
                    )
                )
                + "\n\n"
            )
        yield "data: [DONE]\n\n"

    return StreamingResponse(chunks(), media_type="text/event-stream")


app = Starlette(
    routes=[
        Route("/health", api),
        Route("/v1/models", api),
        Route("/v1/chat/completions", api, methods=["POST"]),
    ],
    lifespan=lifespan,
)
if __name__ == "__main__":
    uvicorn.run(
        app, host="0.0.0.0", port=8001, access_log=False, limit_concurrency=8, ws="none"
    )
