# Baselar Local

Baselar runs on your computer for studying with PDFs. The library, PDF extraction and passage ranking run locally. Gemini receives text for embeddings and speech. The browser workspace requires no account.

## Start

Use Docker Engine 28 or newer with Compose v2, or Docker Desktop with equivalent loopback publishing. From this directory:

```sh
mkdir -p .local
docker compose up --build -d
docker compose ps
```

Open http://127.0.0.1:3000. Port 3000 must be free. If startup fails, inspect `docker compose logs migrate app pdf db`. The database and extractor are private to Compose.

## Enable Gemini

Use an editor to save your Gemini Developer API key as the only line in `.local/gemini-api-key`. This directory is ignored by Git. On Linux, restrict access with `chmod 600 .local/gemini-api-key`. If your user ID differs from 1000, export `BASELAR_UID=$(id -u)` and `BASELAR_GID=$(id -g)` before running Compose. Recreate the app with `docker compose up -d --force-recreate app` after changing configuration. Baselar can browse saved material without a key.

Import a text-based PDF to create an index. When it is ready, search with a question or phrase and open a result at its source page. Read a passage aloud or paste notes into the player. Use the playback controls to change speed and follow the highlighted text. For provider errors, check model access and quota, then retry. For encrypted or image-only PDFs, use a readable text-based copy.

Stop with `docker compose down`. Restart with `docker compose up -d`. The regular shutdown preserves the database volume.

## Provenance

Ported from [Baselar](https://github.com/DanielViniciusAlves/baselar/tree/8ae93076eecc56430437cb7d08f4b72720e1999f). See the [license](LICENSE) and [verification notes](docs/local-verification.md).
