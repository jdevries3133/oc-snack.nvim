local client = require("oc-snack.client")

local M = {}

function M.check()
  vim.health.start("oc-snack")

  if vim.fn.has("nvim-0.13") == 1 then
    local version = vim.version()
    vim.health.ok(("Neovim %d.%d.%d"):format(version.major, version.minor, version.patch))
  else
    vim.health.error("Neovim 0.13 or newer is required")
    return
  end

  if type(vim.async) == "table" then
    vim.health.ok("vim.async is available")
  else
    vim.health.error("vim.async is not available")
    return
  end

  if type(vim.net) == "table" and type(vim.net.request) == "function" then
    vim.health.ok("vim.net.request is available")
  else
    vim.health.error("vim.net.request is not available")
    return
  end

  local endpoint, err = client.endpoint()
  if not endpoint then
    vim.health.error(err or "Could not discover the OpenCode server")
    return
  end

  vim.health.ok("OpenCode server: " .. endpoint.url)
  if endpoint.password then
    vim.health.ok("Server password discovered")
  else
    vim.health.warn("No server password found; an authenticated server will reject requests")
  end

  local finished = false
  local request_ok = false
  local result
  client.request("GET", "/api/info", nil, function(request_err, data)
    finished = true
    if request_err then
      result = request_err
    else
      request_ok = true
      result = data
    end
  end, { timeout = 3000 })

  if not vim.wait(3500, function()
    return finished
  end) then
    vim.health.warn("Timed out while connecting to the OpenCode server")
  elseif request_ok then
    local version = type(result) == "table" and result.version or "unknown"
    vim.health.ok("Connected to OpenCode " .. tostring(version))
  else
    vim.health.error("Could not connect to OpenCode: " .. tostring(result))
  end
end

return M
