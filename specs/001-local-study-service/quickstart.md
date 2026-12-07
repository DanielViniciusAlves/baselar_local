# Proposed Quickstart — Local Baselar Study Service

These commands describe the deployment to verify once the implementation is available.

1. Install Docker Engine 28+ with Compose v2 or a Docker Desktop version with equivalent loopback publishing behavior. From the application checkout, create the ignored configuration directory with `mkdir -p .local`, run `docker compose up -d --build` and wait for `docker compose ps` to show the service ready.
2. Open `http://127.0.0.1:3000`. The library opens without signing in and shows AI setup instructions if the key is absent.
3. Put a Gemini API key in the ignored `.local/gemini-api-key` file using a local editor. Restrict local file access and keep the key out of shell history. Run `docker compose up -d --force-recreate app`. Use the same steps to replace the key.
4. Import a readable PDF. Wait for Ready, search with a paraphrase, and open the result at the cited page. Select a passage and listen. Test play, pause, speed and highlighting. Repeat with pasted notes.
5. Run `docker compose down` followed by `docker compose up -d`. Verify your document and search results persist. The regular shutdown command keeps the database volume.
6. For offline verification, block Gemini access and confirm saved documents remain visible while AI actions display recovery guidance. From another device, verify the host’s LAN address cannot open Baselar.

Use `docker compose logs app pdf db` to inspect local startup errors. For quota errors, follow the UI’s retry guidance. For an unreadable or image-only PDF, import a readable text-based copy.
