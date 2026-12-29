--- Minimal HTTP client and server discovery for the OpenCode V2 API.
---
--- OpenCode runs a background service and stores its endpoint and password in
--- `$XDG_STATE_HOME/opencode/service.json` (or `~/.local/state/opencode`).
--- Requests are made with `vim.net.request()` so the plugin has no Lua dependencies.

local M = {}

local DEFAULT_TIMEOUT = 30000

---@type { url?: string, password?: string, timeout?: number }
M.options = {}

local function trim(value)
  if type(value) ~= "string" then
    return ""
  end
  return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function nonempty(value)
  if type(value) == "string" then
    local trimmed = trim(value)
    if trimmed ~= "" then
      return trimmed
    end
  end
  return nil
end

local function read_json(path)
  local file = io.open(path, "r")
  if not file then
    return nil
  end
  local content = file:read("*a")
  file:close()
  if not content or trim(content) == "" then
    return nil
  end
  local ok, decoded = pcall(vim.json.decode, content)
  if ok and type(decoded) == "table" then
    return decoded
  end
  return nil
end

local function config_dir()
  local base = nonempty(vim.env.XDG_CONFIG_HOME) or (vim.fn.expand("~") .. "/.config")
  return base .. "/opencode"
end

local function state_dir()
  local base = nonempty(vim.env.XDG_STATE_HOME) or (vim.fn.expand("~") .. "/.local/state")
  return base .. "/opencode"
end

--- Configure discovery/auth overrides. Called by `require("oc-snack").setup()`.
---@param options { url?: string, password?: string, timeout?: number }|nil
function M.configure(options)
  M.options = options or {}
end

--- Find the running OpenCode server and authentication credentials.
---@return { url: string, password?: string, auth?: string }|nil endpoint
---@return string|nil err
function M.endpoint()
  local options = M.options or {}
  local state = read_json(state_dir() .. "/service.json") or {}
  local config = read_json(config_dir() .. "/service.json") or {}

  local url = nonempty(options.url)
    or nonempty(vim.env.OPENCODE_SERVER)
    or nonempty(vim.env.OPENCODE_SERVER_URL)
    or nonempty(state.url)
    or nonempty(config.url)

  if not url then
    return nil,
      "OpenCode server not found. Start OpenCode (`opencode service start`) or set `url` in require('oc-snack').setup()."
  end

  if not url:match("^https?://") then
    url = "http://" .. url
  end
  url = url:gsub("/+$", "")

  local password = nonempty(options.password)
    or nonempty(vim.env.OPENCODE_SERVER_PASSWORD)
    or nonempty(state.password)
    or nonempty(config.password)

  local endpoint = { url = url }
  if password then
    endpoint.password = password
    endpoint.auth = "Basic " .. vim.base64.encode("opencode:" .. password)
  end
  return endpoint
end

--- Percent-encode a URI component (for query strings and paths).
---@param value string
---@return string
function M.encode_uri_component(value)
  return (tostring(value):gsub("[^%w%-%._~]", function(char)
    return string.format("%%%02X", string.byte(char))
  end))
end

local function error_from_response(status, decoded, raw_body)
  local message
  if type(decoded) == "table" then
    message = decoded.message or decoded.error or decoded._tag
    if type(message) ~= "string" then
      message = vim.inspect(message)
    end
  elseif raw_body and trim(raw_body) ~= "" then
    message = trim(raw_body):sub(1, 500)
  end
  message = message or "request failed"
  local result = string.format("HTTP %d: %s", status, message)
  if status == 401 then
    result = result .. " (check the OpenCode server password)"
  end
  return result
end

--- Perform an HTTP request to the OpenCode server.
---
--- The callback is always invoked on the main loop as `callback(err, data, status)`.
---@param method string
---@param path string
---@param body table|nil
---@param callback fun(err: string|nil, data: any, status: integer|nil)
---@param opts? { timeout?: number }
function M.request(method, path, body, callback, opts)
  opts = opts or {}
  callback = callback or function() end
  local endpoint, endpoint_err = M.endpoint()
  if not endpoint then
    vim.schedule(function()
      callback(endpoint_err)
    end)
    return
  end

  if type(vim.net) ~= "table" or type(vim.net.request) ~= "function" then
    vim.schedule(function()
      callback("Neovim 0.12 or newer is required to talk to OpenCode (vim.net.request is unavailable)")
    end)
    return
  end

  local timeout = tonumber(opts.timeout or (M.options or {}).timeout or DEFAULT_TIMEOUT) or DEFAULT_TIMEOUT
  local headers = {
    Accept = "application/json",
    ["Content-Type"] = "application/json",
  }
  if endpoint.auth then
    headers.Authorization = endpoint.auth
  end

  local request_opts = {
    headers = headers,
    -- Do not retry automatically: retrying a POST could queue a duplicate prompt.
    retry = 0,
  }
  if body ~= nil then
    request_opts.body = vim.json.encode(body)
  end

  local finished = false
  local timer
  local job

  local function finish(err, data, status)
    if finished then
      return
    end
    finished = true
    if timer then
      local handle = timer
      timer = nil
      pcall(function()
        handle:stop()
        handle:close()
      end)
    end
    vim.schedule(function()
      callback(err, data, status)
    end)
  end

  local function on_response(err, response)
    local status = response and tonumber(response.status) or nil
    local raw_body = response and type(response.body) == "string" and response.body or ""

    if err then
      if status and status >= 400 then
        local decoded
        if trim(raw_body) ~= "" then
          local ok, value = pcall(vim.json.decode, raw_body)
          if ok then
            decoded = value
          end
        end
        finish(error_from_response(status, decoded, raw_body), decoded, status)
        return
      end
      local message = trim(tostring(err))
      if message == "" then
        message = "request failed"
      elseif message:lower():find("failed to connect", 1, true) and not message:find("opencode service start", 1, true) then
        message = message .. " (is OpenCode running? try `opencode service start`)"
      end
      finish(message)
      return
    end

    if not status or status == 0 then
      finish("Unexpected response from OpenCode server")
      return
    end

    local decoded
    if trim(raw_body) ~= "" then
      local ok, value = pcall(vim.json.decode, raw_body)
      if ok then
        decoded = value
      end
    end

    if status < 200 or status >= 300 then
      finish(error_from_response(status, decoded, raw_body), decoded, status)
      return
    end

    finish(nil, decoded, status)
  end

  local ok, result = pcall(vim.net.request, method, endpoint.url .. path, request_opts, on_response)
  if not ok then
    finish(tostring(result))
    return
  end
  job = result
  if finished then
    return
  end

  timer = vim.defer_fn(function()
    timer = nil
    if finished then
      return
    end
    if job and type(job.close) == "function" then
      pcall(function()
        job:close()
      end)
    end
    finish("Request timed out after " .. tostring(timeout) .. " ms")
  end, timeout)
end

return M
