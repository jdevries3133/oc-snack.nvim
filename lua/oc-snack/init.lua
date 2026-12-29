--- oc-snack.nvim: a small Neovim <-> OpenCode integration.
---
--- The plugin does not create any keymaps. Map the exposed functions or
--- commands in your own configuration (see README.md for examples).

local api = require("oc-snack.api")
local client = require("oc-snack.client")
local view = require("oc-snack.view")

local M = {}

local defaults = {
  -- Override OpenCode server discovery (normally read from the service state file).
  url = nil,
  password = nil,
  timeout = 30000,
  notify = true,

  session = {
    -- Directory for new sessions. Defaults to Neovim's working directory.
    directory = nil,
    -- Optional agent/model used when creating sessions.
    agent = nil,
    -- A table `{ providerID = ..., id = ... }` or a "provider/model" string.
    model = nil,
    -- "directory" lists sessions in the current directory first (falling back to
    -- all recent sessions when none are found there); "all" always lists all.
    scope = "directory",
    limit = 100,
  },

  web = {
    -- Include the local service password in the browser URL so the web client
    -- authenticates automatically. Set to false to rely on browser login state.
    include_password = true,
    -- Optional command prefix for opening URLs (passed to vim.ui.open).
    open_cmd = nil,
  },
}

M.config = vim.deepcopy(defaults)

local state = {
  ---@type table|nil
  session = nil,
}

local function notify(message, level)
  if M.config.notify == false then
    return
  end
  vim.notify("OpenCode: " .. tostring(message), level or vim.log.levels.INFO)
end

local function session_directory()
  local dir = M.config.session and M.config.session.directory
  if type(dir) == "function" then
    dir = dir()
  end
  if type(dir) == "string" and dir ~= "" then
    local expanded = vim.fn.fnamemodify(vim.fn.expand(dir), ":p")
    expanded = expanded:gsub("/+$", "")
    return expanded ~= "" and expanded or "/"
  end
  return vim.fn.getcwd()
end

local function parse_model(model)
  if type(model) == "table" then
    return model
  end
  if type(model) ~= "string" or model == "" then
    return nil
  end
  local variant
  local base = model
  local variant_part = base:match("#([^#]+)$")
  if variant_part then
    variant = variant_part
    base = base:sub(1, #base - #variant_part - 1)
  end
  local provider, id = base:match("^([^/]+)/(.+)$")
  if not provider then
    return nil
  end
  local ref = { providerID = provider, id = id }
  if variant then
    ref.variant = variant
  end
  return ref
end

local function single_line(value)
  return (tostring(value):gsub("%s+", " "))
end

local function session_name(session)
  if not session then
    return "session"
  end
  if type(session.title) == "string" and session.title ~= "" then
    return single_line(session.title)
  end
  return session.id or "untitled session"
end

local function relative_time(ms)
  if type(ms) ~= "number" then
    return nil
  end
  local diff = math.max(0, os.time() - math.floor(ms / 1000))
  if diff < 60 then
    return "just now"
  elseif diff < 3600 then
    return string.format("%dm ago", math.floor(diff / 60))
  elseif diff < 86400 then
    return string.format("%dh ago", math.floor(diff / 3600))
  elseif diff < 604800 then
    return string.format("%dd ago", math.floor(diff / 86400))
  end
  return os.date("%Y-%m-%d", math.floor(ms / 1000))
end

local function format_session(session, directory)
  local is_current = state.session ~= nil and state.session.id == session.id
  local parts = { session_name(session) }
  if type(session.time) == "table" then
    local when = relative_time(session.time.updated or session.time.created)
    if when then
      table.insert(parts, when)
    end
  end
  local dir = session.location and session.location.directory
  if directory and dir and dir ~= directory then
    table.insert(parts, vim.fn.fnamemodify(dir, ":~"))
  end
  return (is_current and "● " or "  ") .. table.concat(parts, "  ·  ")
end

--- Get the selected session, if any.
function M.get_current_session()
  return state.session
end

--- Get the selected session ID, if any.
function M.get_current_session_id()
  return state.session and state.session.id or nil
end

--- Set the current session (useful for integrations/statuslines/tests).
---@param session table|nil
function M.set_current_session(session)
  state.session = session
end

local function create_session(callback)
  api.create_session({
    directory = session_directory(),
    agent = M.config.session and M.config.session.agent or nil,
    model = parse_model(M.config.session and M.config.session.model),
  }, function(err, session)
    if err then
      return callback(err)
    end
    state.session = session
    callback(nil, session)
  end)
end

--- Create and select a new OpenCode session in the current directory.
function M.new_session()
  create_session(function(err, session)
    if err then
      notify("Failed to create session: " .. err, vim.log.levels.ERROR)
      return
    end
    notify("New session: " .. session_name(session))
  end)
end

local function with_session(callback)
  if state.session and state.session.id then
    return callback(nil, state.session, false)
  end
  create_session(function(err, session)
    if err then
      notify("Failed to create session: " .. err, vim.log.levels.ERROR)
      return callback(err)
    end
    callback(nil, session, true)
  end)
end

local function submit_text(text, callback)
  with_session(function(err, session, created)
    if err then
      if callback then
        callback(err)
      end
      return
    end
    api.send_prompt(session.id, text, function(prompt_err)
      if prompt_err then
        notify("Failed to send prompt: " .. prompt_err, vim.log.levels.ERROR)
        if callback then
          callback(prompt_err)
        end
        return
      end
      if created then
        notify("Prompt sent to new session: " .. session_name(session))
      else
        notify("Prompt sent to " .. session_name(session))
      end
      if callback then
        callback(nil, session)
      end
    end)
  end)
end

-- Open a prompt buffer in a regular split window. Submit with <C-s>
-- (or <CR> in normal mode); cancel with <C-c> or :q.
---@param opts { title?: string, allow_empty?: boolean }
---@param on_submit fun(text: string)
local function open_prompt_buffer(opts, on_submit)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })

  vim.cmd("botright split")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  -- Set the filetype after the buffer is shown in the prompt window so
  -- markdown ftplugins and user FileType autocmds (syntax, wrapping, etc.)
  -- apply to this window.
  vim.bo[buf].filetype = "markdown"

  local done = false

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    if vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end

  local function cancel()
    if done then
      return
    end
    done = true
    close()
  end

  local function submit()
    if done then
      return
    end
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    done = true
    close()
    if not opts.allow_empty then
      text = vim.trim(text)
      if text == "" then
        return
      end
    end
    on_submit(text)
  end

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      done = true
    end,
  })

  vim.keymap.set({ "i", "n" }, "<C-s>", submit, {
    buffer = buf,
    silent = true,
    desc = "OpenCode: submit prompt",
  })
  vim.keymap.set("n", "<CR>", submit, {
    buffer = buf,
    silent = true,
    desc = "OpenCode: submit prompt",
  })
  vim.keymap.set({ "i", "n" }, "<C-c>", cancel, {
    buffer = buf,
    silent = true,
    desc = "OpenCode: cancel prompt",
  })

  -- Start in insert mode so the buffer behaves like a regular prompt.
  vim.schedule(function()
    if
      not done
      and vim.api.nvim_win_is_valid(win)
      and vim.api.nvim_get_current_win() == win
    then
      vim.cmd("startinsert!")
    end
  end)
end

--- Submit a prompt to the current session (creating one if needed).
--- When `text` is nil/empty, open a prompt buffer for composing it.
---@param text string|nil
---@param callback? fun(err: string|nil, session: table|nil)
function M.prompt(text, callback)
  if type(text) == "string" then
    if vim.trim(text) == "" then
      return
    end
    return submit_text(text, callback)
  end

  open_prompt_buffer({ title = "OpenCode prompt" }, function(input)
    submit_text(input, callback)
  end)
end

local function get_visual_selection()
  -- Inside a visual-mode Lua callback `mode()` is "v"/"V"/CTRL-V, while
  -- `visualmode()` is only populated after leaving visual mode.
  local current_mode = vim.fn.mode()
  local mode
  if current_mode == "v" or current_mode == "V" or current_mode == "\22" then
    mode = current_mode
  else
    mode = vim.fn.visualmode()
  end
  if mode == "" then
    mode = "v"
  end
  local start_pos = vim.fn.getpos("v")
  local end_pos = vim.fn.getpos(".")

  if vim.fn.exists("*getregion") == 1 then
    local ok, lines = pcall(vim.fn.getregion, start_pos, end_pos, { type = mode })
    if ok and type(lines) == "table" then
      return table.concat(lines, "\n")
    end
  end

  local start_line, start_col = start_pos[2], start_pos[3]
  local end_line, end_col = end_pos[2], end_pos[3]
  if start_line > end_line then
    start_line, end_line = end_line, start_line
    start_col, end_col = end_col, start_col
  end
  local lines = vim.api.nvim_buf_get_lines(0, start_line - 1, end_line, false)
  if #lines == 0 then
    return ""
  end
  if mode == "V" then
    return table.concat(lines, "\n")
  end
  if #lines == 1 then
    return lines[1]:sub(start_col, end_col)
  end
  lines[1] = lines[1]:sub(start_col)
  lines[#lines] = lines[#lines]:sub(1, end_col)
  return table.concat(lines, "\n")
end

--- Submit a prompt with the current visual selection attached as context.
---@param callback? fun(err: string|nil, session: table|nil)
function M.prompt_visual(callback)
  local selection = get_visual_selection()
  if vim.trim(selection) == "" then
    return M.prompt(nil, callback)
  end
  open_prompt_buffer({
    title = "OpenCode prompt (selection will be attached)",
    allow_empty = true,
  }, function(input)
    local instruction = vim.trim(input)
    local text = instruction == "" and selection or (instruction .. "\n\n" .. selection)
    if vim.trim(text) == "" then
      return
    end
    submit_text(text, callback)
  end)
end

--- List OpenCode sessions and let the user pick one.
---@param callback? fun(err: string|nil, session: table|nil)
function M.select_session(callback)
  local directory = session_directory()
  local limit = M.config.session and M.config.session.limit or 100
  local scope = M.config.session and M.config.session.scope or "directory"

  local function show(err, sessions)
    if err then
      notify("Failed to list sessions: " .. err, vim.log.levels.ERROR)
      if callback then
        callback(err)
      end
      return
    end
    if #sessions == 0 then
      notify(
        "No OpenCode sessions found. Create one with :OpenCodeNew.",
        vim.log.levels.WARN
      )
      if callback then
        callback(nil, nil)
      end
      return
    end

    vim.ui.select(sessions, {
      prompt = "Select an OpenCode session",
      kind = "oc-snack-sessions",
      format_item = function(session)
        return format_session(session, directory)
      end,
    }, function(choice)
      if not choice then
        if callback then
          callback(nil, nil)
        end
        return
      end
      state.session = choice
      notify("Selected session: " .. session_name(choice))
      if callback then
        callback(nil, choice)
      end
    end)
  end

  if scope == "all" then
    return api.list_sessions({ limit = limit }, show)
  end

  api.list_sessions({ directory = directory, limit = limit }, function(err, sessions)
    if err or #sessions > 0 then
      return show(err, sessions or {})
    end
    -- No sessions at this exact directory: fall back to all recent sessions.
    api.list_sessions({ limit = limit }, show)
  end)
end

--- Open a session's whole timeline in an editable markdown-like buffer in the
--- current window (no split is created). The view keeps the readable detail
--- level of the web timeline: prompts, responses, compact tool summaries, and
--- timeline markers, without raw payloads or full tool output.
---@param session? table|string Session table or ID (defaults to the current session)
---@param callback? fun(err: string|nil, buf: integer|nil)
function M.view(session, callback)
  if type(session) == "function" then
    callback = session
    session = nil
  end

  local target
  if type(session) == "string" and session ~= "" then
    if state.session and state.session.id == session then
      target = state.session
    else
      target = { id = session }
    end
  elseif type(session) == "table" and type(session.id) == "string" and session.id ~= "" then
    target = session
  else
    target = state.session
  end

  if type(target) ~= "table" or type(target.id) ~= "string" or target.id == "" then
    local err = "No current session. Select one with :OpenCodeSessions or create one with :OpenCodeNew."
    notify(err, vim.log.levels.WARN)
    if callback then
      callback(err)
    end
    return
  end

  local win = vim.api.nvim_get_current_win()
  api.list_messages(target.id, function(err, messages)
    if err then
      notify("Failed to load session timeline: " .. err, vim.log.levels.ERROR)
      if callback then
        callback(err)
      end
      return
    end
    local buf = view.open(win, target, messages)
    notify("Loaded timeline for " .. session_name(target))
    if callback then
      callback(nil, buf)
    end
  end)
end

--- Build the web client URL for the current session.
---@return string|nil url
---@return string|nil err
function M.web_url()
  if not state.session or not state.session.id then
    return nil, "No current session. Select one with :OpenCodeSessions or create one with :OpenCodeNew."
  end
  local endpoint, endpoint_err = client.endpoint()
  if not endpoint then
    return nil, endpoint_err
  end
  local url = endpoint.url .. "/session/" .. client.encode_uri_component(state.session.id)
  if M.config.web and M.config.web.include_password ~= false and endpoint.password then
    url = url .. "?password=" .. client.encode_uri_component(endpoint.password)
  end
  return url
end

--- Open the OpenCode web client for the current session in the browser.
function M.open_web()
  local url, err = M.web_url()
  if not url then
    notify(err, vim.log.levels.WARN)
    return
  end
  local open_opts
  if M.config.web and M.config.web.open_cmd then
    open_opts = { cmd = M.config.web.open_cmd }
  end
  local proc, open_err = vim.ui.open(url, open_opts)
  if not proc then
    notify("Could not open browser: " .. tostring(open_err or "unknown error"), vim.log.levels.ERROR)
    return
  end
  notify("Opened web client for " .. session_name(state.session))
end

local function define_commands()
  vim.api.nvim_create_user_command("OpenCodePrompt", function(args)
    if args.args and args.args ~= "" then
      M.prompt(args.args)
    else
      M.prompt()
    end
  end, { nargs = "*", desc = "Submit a prompt to OpenCode" })

  vim.api.nvim_create_user_command("OpenCodeSessions", function()
    M.select_session()
  end, { desc = "Select an OpenCode session" })

  vim.api.nvim_create_user_command("OpenCodeNew", function()
    M.new_session()
  end, { desc = "Create a new OpenCode session" })

  vim.api.nvim_create_user_command("OpenCodeOpen", function()
    M.open_web()
  end, { desc = "Open the OpenCode web client for the current session" })

  vim.api.nvim_create_user_command("OpenCodeView", function(args)
    local session_id = args.args and vim.trim(args.args) ~= "" and vim.trim(args.args) or nil
    M.view(session_id)
  end, { nargs = "?", desc = "View the current session timeline" })
end

--- Configure the plugin and register its user commands. Calling this is
--- optional when the defaults are sufficient. No keymaps are created.
---@param opts? table
---@return table
function M.setup(opts)
  local config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), vim.deepcopy(opts or {}))
  M.config = config

  client.configure({
    url = config.url,
    password = config.password,
    timeout = config.timeout,
  })

  define_commands()

  M._configured = true
  return M
end

--- Called from plugin/oc-snack.lua so commands work without setup().
function M._auto_setup()
  if not M._configured then
    M.setup()
  end
end

return M
