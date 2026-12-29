# oc-snack.nvim

A small, dependency-free Neovim plugin for [OpenCode](https://opencode.ai/) (V2).

The plugin does not install any keymaps. It exposes Lua functions and commands
that you can bind however you like.

## Requirements

- Neovim 0.13+ (uses `vim.async`, `vim.net.request`, `vim.json`, `vim.base64`, and `vim.ui`)
- OpenCode V2 with its background service available (start it with
  `opencode service start` if needed)

## Installation

Install `oc-snack.nvim` with any plugin manager (or add the repository to your
`runtimepath`/`packpath`). No plugin-manager-specific configuration is needed.

Then add this to your Neovim config (`init.lua` or a file sourced from it):

```lua
local oc = require("oc-snack")

-- Optional: configure the plugin. All fields have sensible defaults.
oc.setup({
  session = {
    scope = "directory",
  },
})

-- Keymaps are intentionally not installed by the plugin; set them yourself.
vim.keymap.set("n", "<leader>ap", function()
  oc.prompt()
end, { desc = "OpenCode: submit prompt" })

vim.keymap.set("x", "<leader>ap", function()
  oc.prompt_visual()
end, { desc = "OpenCode: submit prompt with selection" })

vim.keymap.set("n", "<leader>as", function()
  oc.select_session()
end, { desc = "OpenCode: select session" })

vim.keymap.set("n", "<leader>an", function()
  oc.new_session()
end, { desc = "OpenCode: new session" })

vim.keymap.set("n", "<leader>ao", function()
  oc.open_web()
end, { desc = "OpenCode: open web client" })

vim.keymap.set("n", "<leader>av", function()
  oc.view()
end, { desc = "OpenCode: view session timeline" })

vim.keymap.set("n", "<leader>az", function()
  oc.zoing()
end, { desc = "OpenCode: zoing (new worktree session)" })
```

Calling `setup()` is optional when the defaults are enough; loading the plugin
registers the commands automatically.

## Try it out with the e2e harness

From a checkout of this repository, launch a clean Neovim instance (`--clean`)
with only `oc-snack.nvim` loaded, the mappings above configured, and leader set
to `Space`:

```sh
./scripts/e2e.sh
```

Useful variants:

```sh
./scripts/e2e.sh /path/to/project   # run in a specific project directory
./scripts/e2e.sh --sandbox          # run in a fresh temp dir with a demo file
./scripts/e2e.sh --check            # headless smoke check (mappings/commands/API)
```

In the launched instance, `:checkhealth oc-snack` verifies the connection to
the OpenCode service. The harness does not modify your Neovim config.

## Commands

| Command                          | Description                                        |
| -------------------------------- | -------------------------------------------------- |
| `:OpenCodePrompt [text]`         | Submit a prompt (opens a prompt buffer when omitted) |
| `:OpenCodeSessions`              | Pick an OpenCode session                            |
| `:OpenCodeNew`                   | Create a new session in the current directory       |
| `:OpenCodeOpen`                  | Open the current session in the web client          |
| `:OpenCodeView [session-id]`     | View the session timeline in the current window     |
| `:OpenCodeZoing [text]`          | Start a zoing: prompt in a new session in a new worktree |

When no prompt text is given (or when `oc.prompt()` / `oc.prompt_visual()` is
called without text), the prompt is composed in a temporary Markdown file
opened in a split window as a regular file buffer. Because it is a real file,
normal file behavior applies: it shows up in the buffer list and jump list,
closing the split leaves it available if you accidentally close it, and
Neovim's usual save/exit behavior (and your personal file-related settings)
apply. You can use normal and insert mode editing there, including multiple
lines, and your usual Markdown syntax highlighting, wrapping, and other
FileType settings apply.

- `<C-s>` (insert or normal mode) or `<CR>` (normal mode) submits the prompt.
- `<C-c>` cancels the prompt and removes the temporary file.
- In `prompt_visual()`, the selected text and its file location are inserted
  into the prompt buffer immediately as an editable Markdown citation (a
  `path:lines` location followed by a fenced code block). The cursor starts in
  insert mode on a blank line after the snippet so you can type an instruction
  below it, and only what remains in the buffer is submitted; editing or
  deleting the citation removes it from the prompt.

## Zoing (new worktree session)

A **zoing** is the plugin primitive for starting a fresh OpenCode session in a
new git worktree with a prompt, while carrying a soft link to the previously
selected session for user extensions. It is not an OpenCode session **fork**:
in OpenCode, `session.fork` / `/fork` / `--fork` copies conversation history
into a child session. A zoing follows OpenCode's `worktree` workflow
(`opencode run --worktree`): create a worktree via `worktree.create`, create a
new session at that worktree's location, then send the prompt.

`oc.zoing()` opens the same Markdown prompt buffer as `oc.prompt()`. On submit
it creates the worktree and session, sends the prompt, waits for OpenCode to
generate the session title (falling back to `nil` if it does not arrive within
10 seconds), and invokes registered `after_zoing` handlers. A zoing is
fire-and-forget: it leaves the current session selection unchanged. Without
text, it opens the prompt buffer; `oc.zoing("text")` submits directly.

```lua
oc.setup({
  hooks = {
    after_zoing = function(ctx)
      -- ctx.session_id: new OpenCode session id
      -- ctx.title: session title (OpenCode-generated after the prompt, or opts.title)
      -- ctx.directory: session directory (worktree + subfolder)
      -- ctx.prompt: submitted prompt text
      -- ctx.previous_session_id: prior selection id (soft link)
      -- ctx.location / ctx.project: source location and project

      -- Example: start a detached tmux session running Neovim on the new
      -- session's timeline.
      local tmux_name = "zoing-" .. ctx.session_id:sub(-6)
      local view_cmd = "lua require('oc-snack').view("
        .. vim.json.encode(ctx.session_id)
        .. ")"

      vim.system({
        "tmux",
        "new-session",
        "-d",
        "-s",
        tmux_name,
        "-c",
        ctx.directory,
        "nvim",
        "-c",
        view_cmd,
      }, { text = true }, function(result)
        if result.code ~= 0 then
          return vim.notify("zoing tmux failed: " .. tostring(result.stderr or ""), vim.log.levels.ERROR)
        end
        vim.notify(("zoing in %s (tmux attach -t %s)"):format(
          ctx.directory,
          tmux_name
        ))
        -- vim.system({ "tmux", "switch-client", "-t", tmux_name })
      end)
    end,
  },
})
```

## Session view

`oc.view()` (or `:OpenCodeView`) loads the whole session timeline and opens it
in the current window, replacing the current buffer instead of creating a
split. The buffer is a plain, editable markdown scratch buffer with no folds or
other interactive elements. It keeps the same readable level of detail as the
web timeline without dumping raw payloads: user prompts and attachments,
assistant responses, compact tool activity summaries (commands, files,
searches, result counts and errors), compaction summaries, and timeline
markers are shown in chronological order. Reasoning text, full tool outputs,
diffs, metadata and raw payloads stay in the web client; open it with
`:OpenCodeOpen` when you want the exhaustive detail. Code snippets and text can
be edited in place, for example to tweak a snippet or rework text into the next
prompt.

## Configuration

```lua
require("oc-snack").setup({
  -- Normally discovered automatically from OpenCode's service state file
  -- (~/.local/state/opencode/service.json or $XDG_STATE_HOME/opencode/service.json).
  url = nil,
  password = nil,
  timeout = 30000, -- milliseconds for API requests
  notify = true,

  session = {
    -- Directory for new sessions. Defaults to Neovim's working directory.
    directory = nil,
    -- Optional agent / model used when creating sessions.
    agent = nil,
    -- "provider/model" (optionally "provider/model#variant") or
    -- { providerID = "...", id = "...", variant = "..." }.
    model = nil,
    -- "directory": sessions in the current directory (falling back to all
    -- recent sessions if none are found there). "all": always list all recent
    -- sessions.
    scope = "directory",
    limit = 100, -- max sessions returned by the picker
  },

  web = {
    -- Include the local service password in the browser URL so the web client
    -- signs in automatically. Set to false if you prefer relying on the
    -- browser's existing OpenCode login.
    include_password = true,
    -- Optional command prefix passed to vim.ui.open (e.g. { "open", "-a", "Safari" }).
    open_cmd = nil,
  },

  hooks = {
    -- Called after a zoing creates its worktree and session and sends the
    -- prompt. Receives a context table (see Zoing above).
    after_zoing = nil,
  },
})
```

## How it works

- **Server discovery**: reads the OpenCode V2 background service endpoint and
  password from `$XDG_STATE_HOME/opencode/service.json` (falling back to
  `$XDG_CONFIG_HOME/opencode/service.json`). You can also set `url`/`password`
  in `setup()`, or use the `OPENCODE_SERVER` / `OPENCODE_SERVER_URL` and
  `OPENCODE_SERVER_PASSWORD` environment variables.
- **Prompting**: composes multi-line prompts in a temporary Markdown file
  buffer, then sends `POST /api/session/:id/prompt`. If no session is selected
  yet, a new session is created in the current directory first.
- **Session picker**: lists top-level, non-archived sessions for the current
  directory (`GET /api/session?directory=...`, falling back to all recent
  sessions when none are found there) and uses `vim.ui.select`, so pickers like
  `snacks.nvim`, Telescope, or fzf-lua can be used if configured.
- **New session**: creates a session at the current directory with
  `POST /api/session`.
- **Zoing**: resolves the current directory's project with `GET /api/location`,
  creates a worktree with `POST /api/worktree`, creates a session at the
  worktree's directory with `POST /api/session`, sends the prompt, fetches the
  generated session title, then runs `after_zoing` handlers.
- **Web client**: opens `/session/<id>` (plus the local password when
  `web.include_password` is enabled) using `vim.ui.open`.
- **Timeline view**: follows message pagination to load the full session and
  renders it as an editable markdown-like scratch buffer in the current window.
  Loading the timeline also marks the session's latest idle transition as
  viewed, so the thread is read in OpenCode.

All requests run asynchronously and report failures through `vim.notify`.

## Lua API

```lua
local oc = require("oc-snack")

oc.setup(opts)
oc.prompt("Explain this function", function(err, session) end)
oc.prompt() -- opens a prompt buffer
oc.prompt_visual() -- opens a prompt buffer pre-filled with the visual selection and location
oc.zoing([text_or_opts], [callback]) -- new worktree session; opens prompt buffer without text
oc.new_session()
oc.select_session(function(err, session) end)
oc.open_web()
oc.view([session], [callback]) -- session table or id, defaults to current session

oc.get_current_session()
oc.get_current_session_id()
oc.web_url()
```

## Health check

```vim
:checkhealth oc-snack
```
