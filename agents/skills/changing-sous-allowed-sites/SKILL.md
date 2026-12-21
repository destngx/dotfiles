---
name: changing-sous-allowed-sites
description: Send a change to what sous sessions may reach to the right repo, file and Mac the first time. Allowed network sites are grants in the dotfiles sous/config.toml, either shared on GitHub or private to the mini, and take effect after the owner's nix switch. Read-only commands are a table in the monorepo's apps/sous and take effect after a sous reinstall. Use when the owner, the sous mate, a machine mate or a worker wants a site opened or closed for workers ("let workers reach <site>", "add a status site to the allow list", "pi should run jq without asking"), when writing the brief for such a change, or when a worker says a site or command is blocked. Not for a profile's models or effort, a capability or role, or the [guard] floor. Not for a site that answers 403 to automated clients, because no list fixes that.
---

# changing-sous-allowed-sites

Sous keeps two lists that decide what a confined session may do without asking: the network sites its sandbox lets through, and the Bash commands Claude and pi both run as read-only. They live in different repos and take effect in different ways. A brief sent to the wrong place wastes a worker. On 2026-12-14 a brief to open one site went to the monorepo, whose apps/sous holds no host list, and the worker stopped. The right change was one line in dotfiles.

Read this before you write or take such a brief.

## Where each list lives

| What | Repo and file | Where it changes | What happens after |
|---|---|---|---|
| Sites the workers on every Mac reach | dotfiles `sous/config.toml`, a `[grants.NAME]` table with `domains = [...]` | the Air with base `main` (writing-a-sous-brief rule 1), a PR, a merge | the owner runs `bin/nix-rebuild <host dir> switch` on each Mac; the next session launched there has the site |
| Sites that only the mini's workers reach ("Mini only", such as `[grants.status-hosts]`, the news and status sites) | dotfiles `sous/config.toml` on the mini, inside its private local commit `feat: <mini host> nix host` | only on the mini, never pushed | the owner runs `bin/nix-rebuild <host dir> switch` on the mini |
| Sites the Lenovo's workers reach | dotfiles `sous/config.windows.toml`, in its own `[grants.NAME]` tables. The copy on GitHub has placeholder machine names; only the mini has the real ones | the Air for the grant line, in the same PR as the shared Mac grant | the owner runs `bin/sous-windows-push` on the mini. It copies the file to the Lenovo and restarts the engine there |
| Bash commands Claude and pi run as read-only | the monorepo, `apps/sous/internal/confine/readonly.go`, the `ReadOnlyCommands` table. pi's guard reads it, and Claude workers and reviewers read it through the `sous hook bash-guard` PreToolUse hook | a sous ship task on the monorepo, through the Mac that `[land.on]` names for it | the owner installs the new sous build (`nx run sous:load-agent`) on each Mac |

### Sites: one list, for Claude and pi sessions

- The engine has no host built in. With no grants in the config, no site is open.
- A grant's `domains` are host names, or `host:port` for a single port. Wildcards are refused.
- At each launch sous adds the hosts in the profile's `domains` to every grant's `domains`, and writes the result as `sandbox.network.allowedDomains` in the session's settings. Claude Code's sandbox proxy lets only those hosts through.
- A profile's `domains = ["*"]` lets WebFetch reach any host but opens no sandbox domain. So `curl` and `git` in Bash still can't reach a site. To open a site to Bash, add it to a grant.
- pi sessions reach the same sites. The pi guard runs each Bash command of a worker or reviewer through `sous pi-bash`, which reads the same `allowedDomains` from the session's settings, starts a site filter on 127.0.0.1 that lets only those hosts through, opens only that port in the command's Seatbelt profile and sets `HTTPS_PROXY`, `HTTP_PROXY` and `ALL_PROXY` to it. curl, gh, kubectl, git and Python reach a granted site on pi as on Claude. The owner's rule is one shared list for Claude and pi. Never add a per-agent list or a pi copy: a grant change reaches both agents.
- Web tools are not grants. Claude's WebSearch and WebFetch, and pi's `web_search` and `web_fetch` (the dotfiles pi extensions, which sous loads in every pi worker and reviewer), run in the agent's own process, outside the Bash sandbox. A role has them only where its tools list them (the lookup role), WebFetch only to the profile's `domains`. A Bash `curl` needs the host in a grant on both agents.
- Put a new host in the grant that fits its purpose (a registry in `[grants.package-registries]`), or in a new `[grants.NAME]` with a `why`. Keep the list sorted.

### The live file is read-only

On each Mac, `~/.config/sous/config.toml` is a symlink into the nix store. Home-manager builds it from the dotfiles `sous/config.toml` (`nix/modules/home/apps/sous.nix`). The live file is read-only and no session may write it, so editing it does nothing. Make the change in dotfiles; it reaches the Mac with the switch.

### Shared or mini-only

- **Shared** grants are on GitHub. Change them on the Air in a dotfiles worktree with base `main` (writing-a-sous-brief rule 1), with one commit, a PR and a merge.
- **Mini-only** grants say "Mini only" in their `why`, such as `[grants.status-hosts]`. They exist only in the mini's private local commit `feat: <mini host> nix host`. A mini task folds the new line into that commit (a fixup squashed onto it) and never pushes. Never use `[land.on]` to send a mini dotfiles task to the Air: landing it there would publish that commit.
- When the request doesn't say which kind a new site is, ask the owner. A site that workers on every Mac need is shared. A site for the mini's own monitors is mini-only.

### When it takes effect

The engine reads `config.toml` again at every session launch. That covers the grants and the profiles. A new grant or profile domain needs no engine restart: after the switch, the next session launched on that Mac has it. A session that is already running keeps the settings it was launched with. Restart it with `sous restart task-<id>`, or start a new task. Restart the engine only when its own binary changes: after a new sous build, or on the Lenovo, where `bin/sous-windows-push` restarts it.

## Steps

1. **Name the kind of change.** Is it a site (network) or a command (read-only Bash)? For a site, check that the sandbox really blocked it and not the site itself (see Known pitfalls). Claude and pi sessions reach the same list, so the same grant fixes both.
2. **Pick the repo, file and Mac** from the table above. For a site, ask the owner "shared or mini only?" unless it is already clear.
3. **Write the brief for that repo:**
   - Shared site: repo dotfiles on the Air with base `main`, as writing-a-sous-brief rule 1 requires. It may write only `sous/config.toml`, and `sous/config.windows.toml` when the Lenovo needs the site too. Name the grant and the host. It is config only, so no build or tests.
   - Mini-only site: repo dotfiles on the mini. Fold the line into the private host commit. No push, no PR, no `[land.on]` route.
   - Read-only command: repo monorepo. It may write `apps/sous` and `docs/sous`. Verify with `pnpm nx run sous:test`.
4. **After it lands, give the owner the switch.** The worker never runs it. Send it as a command card: `bin/nix-rebuild <host dir> switch`, run in the dotfiles checkout of each Mac that needs it (every Mac for a shared grant, only the mini for a mini-only one). For the Lenovo, also send `bin/sous-windows-push`, run on the mini. For a command change, send the sous reinstall instead.
5. **Relaunch the session that needed it**, or start a new task. Then check that the new session reaches the site.

## Done when

- The host is in a grant's `domains` in the right file (shared or mini-only), or the command is in `ReadOnlyCommands` on the monorepo's main.
- The owner has run the switch on each Mac that needs it, and `~/.config/sous/config.toml` there shows the host.
- A session launched after the switch reaches the site, with no `sandbox_violations` for it.

## Verify commands

```sh
# The live config has the host (after the switch)
grep -n '<host>' ~/.config/sous/config.toml
readlink ~/.config/sous/config.toml        # a nix store path: edit dotfiles, not this
# In dotfiles: which grant holds the host, and whether it is mini-only
grep -n -B8 '<host>' sous/config.toml
git log --oneline origin/main..HEAD        # on the mini: the private host commit stays local
# Inside a session launched after the switch
curl -sS -o /dev/null -w '%{http_code}\n' https://<host>/
```

## Known pitfalls

- **Sending a site change to the monorepo.** apps/sous holds no host list. The brief goes to dotfiles `sous/config.toml`.
- **Editing the live config.** `~/.config/sous/config.toml` is a nix store link. Editing it does nothing. Nothing changes until a switch from dotfiles.
- **Expecting `domains = ["*"]` to open Bash.** A profile's `"*"` opens WebFetch only. `curl` and `git` need the host in a grant.
- **Expecting a running pi session to reach a new site.** pi reads the list from the settings a session was launched with, as Claude does. Relaunch it. A pi session launched by a sous build older than D-sous-one-access-list reaches no site at all until sous is reinstalled and the session relaunched.
- **Pushing the mini's private commit.** A mini-only grant goes into the mini's local host commit. No push, no PR, and no `[land.on]` route that sends a mini dotfiles task to the Air.
- **Forgetting the switch.** A merged PR changes nothing on a Mac until the owner runs `bin/nix-rebuild <host dir> switch` there.
- **Restarting the engine for a grant.** It is not needed: the engine reads the config at every launch. Relaunch the session that was already running instead.
- **A block the list cannot fix.** Tell the two cases apart before you change anything:
  - The sandbox blocked it. The tool output has a `<sandbox_violations>` block that names the host with `deny network-outbound`, or the proxy refuses the connection. Adding the host to a grant fixes this.
  - The site refused it. The request went out and came back with an HTTP status, such as a 403 to automated clients, a 429 or a challenge page. The host is already reachable, so a grant changes nothing. Use another source, or ask the owner.
- **Machine names in dotfiles.** dotfiles is public. The skill, briefs and commit messages name the Macs by role (the mini, the Air, the Lenovo) and use `<host dir>`. Only the config itself names the sites it opens.
