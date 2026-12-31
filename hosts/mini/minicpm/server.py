"""Authenticated MiniCPM endpoint for the mini's pinned MLX-LM installation."""

import hmac
import json
from pathlib import Path

from mlx_lm import server

MODEL = "openbmb/MiniCPM5-2B-MLX"
KEY = (Path.home() / ".config/kapitsa/api-key").read_bytes().strip()
if len(KEY) < 32:
    raise RuntimeError("Missing or incomplete local inference key")


class Handler(server.APIHandler):
    def authorized(self):
        header = self.headers.get("Authorization", "").encode()
        if hmac.compare_digest(header, b"Bearer " + KEY):
            return True
        self.send_error(401, "Bearer token required")
        return False

    def do_GET(self):
        if self.path != "/health" and not self.authorized():
            return
        if self.path == "/health":
            data = {"status": "ok", "model": MODEL}
        elif self.path == "/v1/models":
            data = {
                "object": "list",
                "data": [
                    {
                        "id": MODEL,
                        "object": "model",
                        "owned_by": "openbmb",
                        "created": 0,
                    }
                ],
            }
        else:
            self.send_error(404)
            return
        body = json.dumps(data).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.authorized():
            super().do_POST()

    def validate_model_parameters(self):
        super().validate_model_parameters()
        if (
            self.requested_model != MODEL
            or self.adapter is not None
            or self.requested_draft_model != "default_model"
        ):
            raise ValueError(f"Only {MODEL} is served")


def serve(host, port, model_provider):
    # MLX-LM 0.32.2 run() does not forward handler_class to the HTTP server.
    server.mx.distributed.init()
    cache = server.LRUPromptCache(model_provider.cli_args.prompt_cache_size)
    generator = server.ResponseGenerator(model_provider, cache)
    server._run_http_server(host, port, generator, handler_class=Handler)


if __name__ == "__main__":
    server.run = serve
    server.main()
