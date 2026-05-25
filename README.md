# yyc-cc-installer

One-line installer that points [Claude Code](https://claude.com/product/claude-code) at the [yyc.lat](https://yyc.lat) relay.

```bash
curl -fsSL https://yyc.lat/sh/cc.sh | bash
```

This repository is the canonical source for `cc.sh`. The same script is mirrored at [yyc.lat/sh/cc.sh](https://yyc.lat/sh/cc.sh) for the convenience of `curl | bash`. Verify before running:

```bash
curl -fsSL https://yyc.lat/sh/cc.sh -o cc.sh
curl -fsSL https://yyc.lat/sh/cc.sh.sha256 | sha256sum -c -
less cc.sh
bash cc.sh
```

## What the script does

1. Detects your OS (macOS, Linux, WSL, Windows Git Bash) and JSON tooling (`jq` / `node` / `python`).
2. Installs Claude Code via the official native installer, falling back to npm.
3. Writes `ANTHROPIC_BASE_URL=https://yyc.lat` and your YYC API key to `~/.claude/settings.json`. Shell rc files are **not** modified unless you pass `--export-rc`.
4. Sets `hasCompletedOnboarding: true` in `~/.claude.json` so Claude Code skips the Anthropic OAuth flow (which would otherwise fail when pointed at a third-party endpoint).

## Flags

| Flag | What it does |
| --- | --- |
| `--api-key=KEY` | Use this YYC API key (skip the prompt). Lands in shell history — prefer the interactive prompt for sensitive keys. |
| `--base-url=URL` | Override base URL (default `https://yyc.lat`). |
| `--export-rc` | Also export to `.bashrc` / `.zshrc`. Off by default. |
| `--install-only` | Install Claude Code without configuring. |
| `--configure-only` | Configure `~/.claude/settings.json` without installing. |
| `--uninstall` | Remove yyc.lat config from `~/.claude/`. Does **not** uninstall Claude Code itself. |
| `-y`, `--yes` | Non-interactive: never prompt; fail if a value can't be inferred. |
| `-v`, `--version` | Print version. |
| `-h`, `--help` | Show help. |

## Pointing at a different relay

The script defaults to `https://yyc.lat`. To use a different OneAPI / new-api compatible endpoint:

```bash
curl -fsSL https://yyc.lat/sh/cc.sh | bash -s -- --base-url=https://your-relay.example.com
```

## Trust model

- Read the script before running it. `curl | bash` is a trust handoff to whichever domain you pulled it from. The script is short (~380 lines of bash, no minification, no obfuscation).
- The published [SHA256](./cc.sh.sha256) lets you verify the bytes match what's in this repository.
- The script makes no network calls beyond what's required to install Claude Code itself (Anthropic's installer / npm registry / your chosen base URL).

## License

MIT — see [LICENSE](./LICENSE).
