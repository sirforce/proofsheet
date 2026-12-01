---
title: Configuration
tags: [guide, settings]
status: published
owner: docs-team
---

# Configuration

Atlas reads settings from `atlas.toml`, then from the environment.

## Settings

| Setting | Default | Meaning |
| :--- | :---: | :--- |
| `port` | `8080` | Port the server listens on |
| `cache_size` | `256 MB` | Memory for recent results |
| `api_key_header` | `Authorization` | Header that carries the API key |
| `log_level` | `info` | `debug`, `info`, `warn` or `error` |

## Environment

- `ATLAS_API_KEY`: the API key used by the command-line tools
- `ATLAS_PORT`: overrides `port`

> [!TIP]
> Run `atlas config check` to validate the file before deploying.
