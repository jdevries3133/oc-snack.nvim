--- Typed helpers around the subset of the OpenCode HTTP API used by the plugin.

local client = require("oc-snack.client")

local M = {}

local function encode(value)
  return client.encode_uri_component(value)
end

local function noop() end

--- List top-level, non-archived sessions, newest first.
---@param opts { directory?: string, limit?: integer }
---@param callback fun(err: string|nil, sessions: table[]|nil)
function M.list_sessions(opts, callback)
  opts = opts or {}
  callback = callback or noop
  local query = {
    "parentID=null",
    "archived=false",
    "order=desc",
    "limit=" .. tostring(opts.limit or 100),
  }
  if opts.directory and opts.directory ~= "" then
    table.insert(query, "directory=" .. encode(opts.directory))
  end

  client.request("GET", "/api/session?" .. table.concat(query, "&"), nil, function(err, data)
    if err then
      return callback(err)
    end
    local sessions = type(data) == "table" and data.data or {}
    if type(sessions) ~= "table" then
      sessions = {}
    end
    callback(nil, sessions)
  end)
end

--- Create a new session at the given location.
---@param opts { directory?: string, title?: string, agent?: string, model?: table }
---@param callback fun(err: string|nil, session: table|nil)
function M.create_session(opts, callback)
  opts = opts or {}
  callback = callback or noop
  local body = {}
  if opts.directory and opts.directory ~= "" then
    body.location = { directory = opts.directory }
  end
  if opts.title and opts.title ~= "" then
    body.title = opts.title
  end
  if opts.agent and opts.agent ~= "" then
    body.agent = opts.agent
  end
  if opts.model then
    body.model = opts.model
  end

  client.request("POST", "/api/session", body, function(err, data)
    if err then
      return callback(err)
    end
    local session = type(data) == "table" and (data.data or data) or nil
    if type(session) ~= "table" or type(session.id) ~= "string" then
      return callback("OpenCode returned an unexpected response when creating a session")
    end
    callback(nil, session)
  end)
end

--- Send a user prompt to a session. The request returns once the prompt is queued.
---@param session_id string
---@param text string
---@param callback fun(err: string|nil, item: table|nil, status: integer|nil)
function M.send_prompt(session_id, text, callback)
  callback = callback or noop
  local path = "/api/session/" .. encode(session_id) .. "/prompt"
  client.request("POST", path, { text = text }, function(err, data, status)
    if err then
      return callback(err, nil, status)
    end
    local item = type(data) == "table" and (data.data or data) or nil
    callback(nil, item, status)
  end)
end

return M
