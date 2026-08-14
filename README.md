# dsh-agentmemory

Agent-plane tool plugin: connects **dsh** (DeepSeek Harness) to an
**agentmemory** persistent-memory REST API (rohitg00/agentmemory). No MCP,
no skill+CLI indirection — four native tools registered directly on the
harness tool runtime, each backed by one REST call.

Registered tools (visible to every agent after a dsh restart):

| Tool | Endpoint | Purpose |
|------|----------|---------|
| `memory_search` | `POST /agentmemory/search` | semantic + keyword search over stored memories |
| `memory_remember` | `POST /agentmemory/remember` | store a durable memory (type / concepts / files / ttlDays) |
| `memory_forget` | `POST /agentmemory/forget` | delete by `memoryId` or `sessionId` |
| `memory_health` | `GET /agentmemory/health` | connectivity + engine status check |

## Quick install (from this repo)

```bash
git clone https://github.com/Yogioo/dsh-agentmemory
cd dsh-agentmemory
./install.sh                       # agentmemory on the same machine
./install.sh --base-url https://YOUR-HOST:9999   # link a REMOTE agentmemory
```

`install.sh` is idempotent: it copies the plugin into
`~/.dsh/profiles/node_modules/`, links `@deepseek-ai/dsh-tools` /
`@deepseek-ai/schemastery` from your global dsh install, and registers the
entry in `~/.dsh/profiles/web/cordis.patch.yml`. Re-running never duplicates
the patch entry.

Then make the secret reach the dsh process (systemd does not read
`~/.bashrc`) — add to `/etc/systemd/system/dsh.service`:

```ini
Environment=AGENTMEMORY_SECRET=<the agentmemory bearer secret>
```

then `sudo systemctl daemon-reload && sudo systemctl restart dsh`.

Verify: ask any agent to call `memory_health`, or

```bash
curl -s -H "Authorization: Bearer $AGENTMEMORY_SECRET" \
  http://localhost:3111/agentmemory/health        # local
curl -sk -H "Authorization: Bearer $AGENTMEMORY_SECRET" \
  https://YOUR-HOST:9999/agentmemory/health # remote
```

## Manual install (fallback)

1. Copy this directory to `~/.dsh/profiles/node_modules/dsh-agentmemory/`
   (that flat fallback dir is where the dsh loader resolves out-of-tree
   plugins from).
2. Symlink the peer deps from the global dsh install:
   ```bash
   DSH_PKG=$(dirname "$(dirname "$(readlink -f "$(command -v dsh)")")")
   ln -s "$DSH_PKG/node_modules/@deepseek-ai/dsh-tools"   ~/.dsh/profiles/node_modules/@deepseek-ai/
   ln -s "$DSH_PKG/node_modules/@deepseek-ai/schemastery" ~/.dsh/profiles/node_modules/@deepseek-ai/
   ```
3. Add to `~/.dsh/profiles/web/cordis.patch.yml`:
   ```yaml
   - insert:
       - id: agentmemory
         name: dsh-agentmemory
         config:
           baseUrl: http://localhost:3111
           apiKeyEnv: AGENTMEMORY_SECRET
   ```
4. Restart dsh.

## Config (all optional)

| Key | Default | Meaning |
|-----|---------|---------|
| `baseUrl` | `http://localhost:3111` | agentmemory REST base URL (use `https://host:9999` for a remote one) |
| `apiKeyEnv` | `AGENTMEMORY_SECRET` | env var holding the Bearer secret |
| `apiKey` | `''` | literal secret, takes precedence over `apiKeyEnv` |
| `apiKeyFile` | `~/.agentmemory/.env` | dotenv fallback when the env var is unset |
| `timeoutMs` | `30000` | per-request timeout |

Secret resolution order: `config.apiKey` → `process.env[apiKeyEnv]` →
`apiKeyFile` (agentmemory's own `~/.agentmemory/.env`).

## Notes

- **Remote linking**: agentmemory's REST endpoint is reachable over the
  network (Nginx TLS + Bearer auth). Point `baseUrl` at
  `https://<host>:9999` and share the secret — the only access control is
  that bearer token, so treat it like a password.
- **Dependencies**: imports only `@deepseek-ai/dsh-tools` and
  `@deepseek-ai/schemastery`, both resolved from the flat fallback
  directory — no `pnpm install` or network access needed at runtime.
- **Restart**: `cordis.patch.yml` config edits hot-reload; plugin *code*
  changes need a dsh process restart.
- **Shared stores**: with several machines on one memory store, tag
  `memory_remember` entries with `project` / `cwd` and filter searches by
  them to keep namespaces tidy.

## License

MIT — see [LICENSE](LICENSE).
