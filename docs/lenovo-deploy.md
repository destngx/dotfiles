# Deploying apps to the Lenovo

`bin/lenovo-deploy` deploys a monorepo app to the Windows machine, or restarts it there. The mini's machine mate runs it. A worker holds no ssh key and cannot.

| Command | What it does |
| --- | --- |
| `lenovo-deploy web-crawler` | deploys GitHub's `main` |
| `lenovo-deploy market-data-server` | deploys GitHub's `main` |
| `lenovo-deploy <app> --restart` | restarts what is installed there and sends no files; also takes `ai-gateway` |

Add `--print` to see the steps. It connects nowhere.

A deploy clones `main` into a new temporary folder, copies the app's `.env.local` from the main checkout when there is one, runs the app's own `deploy/push-windows.zsh --keep-newer-env`, asks the app for `/health` from the Mac, prints the commit and the answer, and removes the folder. The main checkout is `~/projects/personal/monorepo` or `~/projects/monorepo`, the first that exists. Only its origin and its `.env.local` are used, never its code.

Exit codes: 0 healthy, 64 a command line it does not take (nothing was contacted), 1 a failed clone, push, restart or health check.

## Placeholders

This repo is public, so these hold no real names. A local commit in the mini's dotfiles fills them in:

| File | Placeholder | Real value |
| --- | --- | --- |
| `bin/lenovo-deploy` | `host=windows-host` | what `ssh` takes for the machine, with the login if ssh's config does not name it. The login must be an administrator |
| `bin/lenovo-deploy` | `windows-user` in `projects=` | the account whose `projects` folder holds the apps, the default of `--projects` in the apps' `push-windows.zsh` |
| `sous/config.toml` | `/ABS/PATH` in the five `lenovo-deploy` entries | the folder that holds the mini's dotfiles checkout |

The machine mate runs a command without a prompt only when it is written exactly as its entry, full path included. The entries reach sous with `bin/nix-rebuild <host dir> switch`. On the Air they match nothing.
