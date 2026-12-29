-- Headless smoke check used by `scripts/e2e.sh --check`.
local root = vim.env.OC_SNACK_E2E_ROOT
if type(root) ~= "string" or root == "" then
  io.stderr:write("oc-snack e2e check failed: OC_SNACK_E2E_ROOT is not set\n")
  vim.cmd("cquit 1")
  return
end

local ok = true
local function fail(message)
  io.stderr:write("oc-snack e2e check failed: " .. message .. "\n")
  ok = false
end

for _, mapping in ipairs({
  { "n", " ap" },
  { "x", " ap" },
  { "n", " as" },
  { "n", " an" },
  { "n", " ao" },
  { "n", " av" },
  { "n", " az" },
}) do
  if vim.fn.maparg(mapping[2], mapping[1]) == "" then
    fail(("missing %s-mode mapping for %s"):format(mapping[1], mapping[2]))
  end
end

for _, command in ipairs({ "OpenCodePrompt", "OpenCodeSessions", "OpenCodeNew", "OpenCodeOpen", "OpenCodeView", "OpenCodeZoing" }) do
  if vim.fn.exists(":" .. command) ~= 2 then
    fail("missing :" .. command)
  end
end

if not ok then
  vim.cmd("cquit 1")
  return
end

local client = require("oc-snack.client")
local endpoint, endpoint_err = client.endpoint()
if not endpoint then
  fail(endpoint_err or "could not discover OpenCode server")
  vim.cmd("cquit 1")
  return
end

local finished = false
local request_err
local info
client.request("GET", "/api/info", nil, function(err, data)
  request_err = err
  info = data
  finished = true
end, { timeout = 3000 })

if not vim.wait(4000, function()
  return finished
end) then
  fail("timed out connecting to " .. endpoint.url)
elseif request_err then
  fail(request_err)
end

if not ok then
  vim.cmd("cquit 1")
  return
end

print(
  ("oc-snack e2e OK: clean Neovim loaded the plugin, mappings/commands registered, connected to OpenCode %s at %s"):format(
    tostring(type(info) == "table" and info.version or "unknown"),
    endpoint.url
  )
)
