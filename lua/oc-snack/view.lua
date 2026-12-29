-- Render a condensed, readable OpenCode session timeline as an editable
-- markdown-like buffer. Full reasoning, raw tool outputs, and metadata stay in
-- the web client; this view keeps prompts, responses, tool summaries, and
-- timeline markers.

local M = {}

local function single_line(value)
  return (tostring(value):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function truncate(value, max)
  value = single_line(value)
  if #value <= max then
    return value
  end
  return value:sub(1, max - 1) .. "…"
end

local function inline_code(value, max)
  local text = max and truncate(value, max) or single_line(value)
  local max_run = 0
  for run in text:gmatch("`+") do
    if #run > max_run then
      max_run = #run
    end
  end
  local marker = string.rep("`", max_run + 1)
  local pad = (text:sub(1, 1) == "`" or text:sub(-1) == "`") and " " or ""
  return marker .. pad .. text .. pad .. marker
end

local function format_time(ms)
  if type(ms) ~= "number" then
    return nil
  end
  return os.date("%Y-%m-%d %H:%M:%S", math.floor(ms / 1000))
end

local function format_cost(cost)
  if type(cost) ~= "number" then
    return nil
  end
  return string.format("$%.2f", cost)
end

local function format_model(model)
  if type(model) ~= "table" then
    return nil
  end
  local base
  if type(model.providerID) == "string" and type(model.id) == "string" then
    base = model.providerID .. "/" .. model.id
  elseif type(model.id) == "string" then
    base = model.id
  else
    return nil
  end
  if type(model.variant) == "string" and model.variant ~= "" and model.variant ~= "default" then
    base = base .. "#" .. model.variant
  end
  return base
end

local function format_count(value)
  local text = string.format("%d", value)
  local sign = ""
  if text:sub(1, 1) == "-" then
    sign, text = "-", text:sub(2)
  end
  local grouped = text:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return sign .. grouped
end

local function format_usage(tokens, cost)
  local parts = {}
  if type(tokens) == "table" then
    if type(tokens.input) == "number" then
      table.insert(parts, format_count(tokens.input) .. " in")
    end
    if type(tokens.output) == "number" then
      table.insert(parts, format_count(tokens.output) .. " out")
    end
    if type(tokens.reasoning) == "number" and tokens.reasoning > 0 then
      table.insert(parts, format_count(tokens.reasoning) .. " reasoning")
    end
    if type(tokens.cache) == "table" and type(tokens.cache.read) == "number" then
      table.insert(parts, format_count(tokens.cache.read) .. " cache read")
    end
  end
  local formatted_cost = format_cost(cost)
  if formatted_cost then
    table.insert(parts, formatted_cost)
  end
  if #parts == 0 then
    return nil
  end
  return table.concat(parts, " · ")
end

local function append_block(out, text)
  text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  if text == "" then
    table.insert(out, "")
    return
  end
  for line in (text .. "\n"):gmatch("(.-)\n") do
    table.insert(out, line)
  end
end

local function display_path(path, base)
  if type(path) ~= "string" then
    return nil
  end
  if type(base) == "string" and base ~= "" then
    local prefix = base:gsub("/+$", "") .. "/"
    if path:sub(1, #prefix) == prefix then
      return path:sub(#prefix + 1)
    end
  end
  return path
end

local function first_text(content)
  if type(content) ~= "table" then
    return nil
  end
  for _, item in ipairs(content) do
    if type(item) == "table" and item.type == "text" and type(item.text) == "string" then
      return item.text
    end
  end
  return nil
end

local function first_question(input)
  if type(input) ~= "table" then
    return nil
  end
  local questions = input.questions
  if type(questions) ~= "table" or type(questions[1]) ~= "table" then
    return nil
  end
  local question = questions[1]
  return question.header or question.question
end

local function tool_descriptor(part, input, base)
  local name = part.name
  if type(input) ~= "table" then
    if type(input) == "string" and input ~= "" then
      return inline_code(input, 120)
    end
    return nil
  end
  local path = input.path or input.filePath or input.file
  if name == "shell" or name == "bash" then
    if type(input.command) == "string" and input.command ~= "" then
      return inline_code(input.command, 160)
    end
  elseif name == "execute" then
    if type(input.code) == "string" and input.code ~= "" then
      return inline_code(input.code, 160)
    end
  elseif name == "edit" or name == "multiedit" or name == "write" then
    if path then
      return inline_code(display_path(path, base), 140)
    end
  elseif name == "read" then
    if path then
      local label = inline_code(display_path(path, base), 240)
      if type(input.offset) == "number" or type(input.limit) == "number" then
        local offset = type(input.offset) == "number" and input.offset or 1
        if type(input.limit) == "number" then
          label = label .. string.format(" (lines %d-%d)", offset, offset + input.limit - 1)
        else
          label = label .. string.format(" (from line %d)", offset)
        end
      end
      return label
    end
  elseif name == "grep" then
    if type(input.pattern) == "string" and input.pattern ~= "" then
      return inline_code(input.pattern, 120)
    end
  elseif name == "glob" then
    if type(input.pattern) == "string" and input.pattern ~= "" then
      return inline_code(input.pattern, 120)
    end
  elseif name == "webfetch" then
    if type(input.url) == "string" and input.url ~= "" then
      return inline_code(input.url, 160)
    end
  elseif name == "websearch" then
    if type(input.query) == "string" and input.query ~= "" then
      return inline_code(input.query, 120)
    end
  elseif name == "question" then
    local question = first_question(input)
    if question then
      return inline_code(question, 120)
    end
  elseif name == "subagent" then
    local bits = {}
    if input.agent then
      table.insert(bits, inline_code(input.agent, 40))
    end
    if input.description then
      table.insert(bits, inline_code(input.description, 100))
    end
    if #bits > 0 then
      return table.concat(bits, " ")
    end
  elseif name == "skill" then
    local skill = input.id or input.name
    if skill then
      return inline_code(skill, 80)
    end
  end

  -- Generic fallback: show one useful field instead of dumping the input.
  local fallback = path or input.command or input.query or input.pattern or input.url or input.code
  if fallback ~= nil then
    return inline_code(display_path(fallback, base), 140)
  end
  return nil
end

local function tool_result_summary(part, state)
  local name = part.name
  local metadata = type(state.metadata) == "table" and state.metadata or {}
  local bits = {}

  if name == "grep" then
    local matches = metadata.matches
    if type(matches) ~= "number" then
      local text = first_text(state.content)
      if type(text) == "string" then
        matches = tonumber(text:match("Found (%d+) matches"))
        if not matches and text:lower():find("no matches", 1, true) then
          matches = 0
        end
      end
    end
    if type(matches) == "number" then
      table.insert(bits, string.format("%d match%s", matches, matches == 1 and "" or "es"))
    end
  elseif name == "glob" then
    if type(metadata.count) == "number" then
      local count = metadata.count
      table.insert(bits, string.format("%d file%s", count, count == 1 and "" or "s"))
    end
  elseif name == "edit" or name == "multiedit" then
    local files = metadata.files
    if type(files) == "table" and #files > 0 then
      local additions, deletions = 0, 0
      local have_stats = false
      for _, file in ipairs(files) do
        if type(file) == "table" then
          if type(file.additions) == "number" then
            additions = additions + file.additions
            have_stats = true
          end
          if type(file.deletions) == "number" then
            deletions = deletions + file.deletions
            have_stats = true
          end
        end
      end
      if have_stats then
        table.insert(bits, string.format("+%d -%d", additions, deletions))
      end
      if #files > 1 then
        table.insert(bits, string.format("%d files", #files))
      end
    end
  elseif name == "shell" then
    if type(metadata.exit) == "number" and metadata.exit ~= 0 then
      table.insert(bits, "exit " .. tostring(metadata.exit))
    end
  end

  if metadata.truncated == true then
    table.insert(bits, "truncated")
  end
  if #bits > 0 then
    return table.concat(bits, " · ")
  end
  return nil
end

local function render_tool_line(out, part, base)
  local state = type(part.state) == "table" and part.state or {}
  local name = tostring(part.name or "tool")
  local line = "- " .. name
  local descriptor = tool_descriptor(part, state.input, base)
  if descriptor then
    line = line .. ": " .. descriptor
  end

  local notes = {}
  local status = state.status or "unknown"
  if status ~= "completed" then
    table.insert(notes, tostring(status))
  end
  local summary = tool_result_summary(part, state)
  if summary then
    table.insert(notes, summary)
  end
  if status == "error" then
    local message
    if type(state.error) == "table" then
      message = state.error.message
    elseif state.error ~= nil then
      message = tostring(state.error)
    end
    if message and message ~= "" then
      table.insert(notes, truncate(message, 160))
    end
  end
  if #notes > 0 then
    line = line .. " — " .. table.concat(notes, " · ")
  end
  table.insert(out, line)
end

local function render_user(out, message, base)
  table.insert(out, "## User · " .. (format_time(message.time and message.time.created) or "unknown time"))
  table.insert(out, "")
  if type(message.text) == "string" and message.text ~= "" then
    append_block(out, message.text)
    table.insert(out, "")
  end
  if type(message.files) == "table" and #message.files > 0 then
    local files = {}
    for _, file in ipairs(message.files) do
      local name = type(file) == "table" and (file.name or (type(file.source) == "table" and file.source.uri) or "file")
        or tostring(file)
      table.insert(files, inline_code(display_path(name, base) or name, 120))
    end
    table.insert(out, "Files: " .. table.concat(files, ", "))
    table.insert(out, "")
  end
  if type(message.agents) == "table" and #message.agents > 0 then
    local names = {}
    for _, agent in ipairs(message.agents) do
      if type(agent) == "table" and agent.name then
        table.insert(names, "@" .. tostring(agent.name))
      elseif type(agent) == "string" then
        table.insert(names, "@" .. agent)
      end
    end
    if #names > 0 then
      table.insert(out, "Agents: " .. table.concat(names, ", "))
      table.insert(out, "")
    end
  end
  if type(message.skills) == "table" and #message.skills > 0 then
    local names = {}
    for _, skill in ipairs(message.skills) do
      if type(skill) == "table" then
        table.insert(names, tostring(skill.name or skill.id or "skill"))
      elseif type(skill) == "string" then
        table.insert(names, skill)
      end
    end
    if #names > 0 then
      table.insert(out, "Skills: " .. table.concat(names, ", "))
      table.insert(out, "")
    end
  end
  return true
end

local function render_assistant(out, message, base)
  local lines = {}
  table.insert(lines, "## Assistant · " .. (format_time(message.time and message.time.created) or "unknown time"))
  table.insert(lines, "")

  local tools = {}
  local function flush_tools()
    if #tools == 0 then
      return
    end
    table.insert(lines, "### Tools")
    table.insert(lines, "")
    for _, tool in ipairs(tools) do
      render_tool_line(lines, tool, base)
    end
    table.insert(lines, "")
    tools = {}
  end

  local has_message_body = false
  if type(message.content) == "table" then
    for _, part in ipairs(message.content) do
      if type(part) == "table" then
        if part.type == "text" then
          flush_tools()
          if type(part.text) == "string" and part.text ~= "" then
            table.insert(lines, "### Response")
            table.insert(lines, "")
            append_block(lines, part.text)
            table.insert(lines, "")
            has_message_body = true
          end
        elseif part.type == "tool" then
          table.insert(tools, part)
          has_message_body = true
        end
      end
    end
  end
  flush_tools()

  if message.error ~= nil then
    local message_text
    if type(message.error) == "table" then
      message_text = message.error.message or message.error.type
    else
      message_text = tostring(message.error)
    end
    if message_text and message_text ~= "" then
      table.insert(lines, "Error: " .. truncate(message_text, 200))
      table.insert(lines, "")
      has_message_body = true
    end
  end

  if not has_message_body then
    return false
  end
  for _, line in ipairs(lines) do
    table.insert(out, line)
  end
  while #out > 0 and out[#out] == "" do
    table.remove(out)
  end
  table.insert(out, "")
  return true
end

local function render_note_message(out, kind, message, base)
  local header = "## " .. kind
  if message.time and message.time.created then
    header = header .. " · " .. tostring(format_time(message.time.created))
  end
  table.insert(out, header)
  table.insert(out, "")
  local text
  if type(message.description) == "string" and message.description ~= "" then
    text = message.description
  elseif type(message.text) == "string" and message.text ~= "" then
    text = message.text
  end
  if text then
    append_block(out, truncate(text, 240))
    table.insert(out, "")
  end
  return true
end

local function render_skill(out, message)
  local header = "## Skill"
  if message.name or message.skill then
    header = header .. " · " .. tostring(message.name or message.skill)
  end
  if message.time and message.time.created then
    header = header .. " · " .. tostring(format_time(message.time.created))
  end
  table.insert(out, header)
  table.insert(out, "")
  return true
end

local function render_shell(out, message)
  table.insert(out, "## Shell · " .. (format_time(message.time and message.time.created) or "unknown time"))
  table.insert(out, "")
  local line = ""
  if type(message.command) == "string" then
    line = inline_code(message.command, 200)
  end
  local notes = {}
  if message.status then
    table.insert(notes, tostring(message.status))
  end
  if message.exit ~= nil then
    table.insert(notes, "exit " .. tostring(message.exit))
  end
  if #notes > 0 then
    line = line ~= "" and (line .. " — " .. table.concat(notes, " · ")) or table.concat(notes, " · ")
  end
  if line ~= "" then
    table.insert(out, line)
    table.insert(out, "")
  end
  return true
end

local function render_compaction(out, message)
  local header = { "## Compaction", tostring(message.status or "unknown") }
  if message.reason then
    table.insert(header, tostring(message.reason))
  end
  if message.time and message.time.created then
    table.insert(header, tostring(format_time(message.time.created)))
  end
  table.insert(out, table.concat(header, " · "))
  table.insert(out, "")
  if type(message.summary) == "string" and message.summary ~= "" then
    local lines = {}
    for line in (message.summary .. "\n"):gmatch("(.-)\n") do
      table.insert(lines, line)
    end
    local max_lines = 20
    if #lines > max_lines then
      lines = vim.list_slice(lines, 1, max_lines)
      table.insert(lines, "…")
    end
    append_block(out, table.concat(lines, "\n"))
    table.insert(out, "")
  end
  if message.error ~= nil then
    local text = type(message.error) == "table" and (message.error.message or message.error.type)
      or tostring(message.error)
    if text then
      table.insert(out, "Error: " .. truncate(text, 200))
      table.insert(out, "")
    end
  end
  return true
end

local function render_idle(out, message)
  local header = { "## Idle", tostring(message.outcome or "unknown") }
  if message.time and message.time.created then
    table.insert(header, tostring(format_time(message.time.created)))
  end
  table.insert(out, table.concat(header, " · "))
  table.insert(out, "")
  if message.error ~= nil then
    local text = type(message.error) == "table" and (message.error.message or message.error.type)
      or tostring(message.error)
    if text then
      table.insert(out, "Error: " .. truncate(text, 200))
      table.insert(out, "")
    end
  end
  return true
end

local function render_switch(out, message)
  local label
  if message.type == "model-switched" then
    label = "Model switched"
  elseif message.type == "agent-switched" then
    label = "Agent switched"
  elseif message.type == "location-switched" then
    label = "Location switched"
  else
    label = tostring(message.type or "switch")
  end
  local header = "## " .. label
  if message.time and message.time.created then
    header = header .. " · " .. tostring(format_time(message.time.created))
  end
  table.insert(out, header)
  table.insert(out, "")

  local from, to
  if message.type == "model-switched" then
    from = format_model(message.previous)
    to = format_model(message.model)
  elseif message.type == "agent-switched" then
    from = message.previous
    to = message.agent
  elseif message.type == "location-switched" then
    local function directory(location)
      if type(location) == "table" and type(location.location) == "table" then
        return location.location.directory
      elseif type(location) == "table" then
        return location.directory
      end
      return nil
    end
    from = directory(message.previous)
    to = directory(message.location)
  end
  if from then
    table.insert(out, "- From: " .. inline_code(from, 160))
  end
  if to then
    table.insert(out, "- To: " .. inline_code(to, 160))
  end
  if from or to then
    table.insert(out, "")
  end
  return true
end

local function session_title(session)
  if type(session) == "table" then
    if type(session.title) == "string" and session.title ~= "" then
      return single_line(session.title)
    end
    if session.id then
      return tostring(session.id)
    end
  end
  return "untitled session"
end

--- Render a condensed session timeline to a list of buffer lines.
---@param session table
---@param messages table[]
---@return string[]
function M.render(session, messages)
  session = type(session) == "table" and session or {}
  messages = type(messages) == "table" and messages or {}
  local base = type(session.location) == "table" and session.location.directory or nil
  local out = {}

  table.insert(out, "# Session: " .. session_title(session))
  table.insert(out, "")
  if session.id then
    table.insert(out, "- ID: `" .. tostring(session.id) .. "`")
  end
  if base then
    table.insert(out, "- Directory: `" .. tostring(base) .. "`")
  end
  if type(session.time) == "table" then
    local created = format_time(session.time.created)
    if created then
      table.insert(out, "- Created: " .. created)
    end
    local updated = format_time(session.time.updated)
    if updated then
      table.insert(out, "- Updated: " .. updated)
    end
  end
  if session.agent then
    table.insert(out, "- Agent: `" .. tostring(session.agent) .. "`")
  end
  local model = format_model(session.model)
  if model then
    table.insert(out, "- Model: `" .. model .. "`")
  end
  local usage = format_usage(session.tokens, session.cost)
  if usage then
    table.insert(out, "- Usage: " .. usage)
  end
  table.insert(out, "")

  local rendered = 0
  for _, message in ipairs(messages) do
    if type(message) == "table" then
      local block = {}
      local ok = false
      local kind = message.type
      if kind == "user" then
        ok = render_user(block, message, base)
      elseif kind == "assistant" then
        ok = render_assistant(block, message, base)
      elseif kind == "system" then
        ok = render_note_message(block, "System", message, base)
      elseif kind == "synthetic" then
        ok = render_note_message(block, "Synthetic", message, base)
      elseif kind == "skill" then
        ok = render_skill(block, message)
      elseif kind == "shell" then
        ok = render_shell(block, message)
      elseif kind == "compaction" then
        ok = render_compaction(block, message)
      elseif kind == "idle" then
        ok = render_idle(block, message)
      else
        ok = render_switch(block, message)
      end

      if ok and #block > 0 then
        if rendered > 0 then
          table.insert(out, "---")
          table.insert(out, "")
        end
        for _, line in ipairs(block) do
          table.insert(out, line)
        end
        rendered = rendered + 1
      end
    end
  end

  while #out > 0 and out[#out] == "" do
    table.remove(out)
  end
  if #out == 0 then
    table.insert(out, "")
  end
  return out
end

--- Open the rendered timeline in an editable buffer in `win` (defaults to the
--- current window). No split is created.
---@param win integer|nil
---@param session table
---@param messages table[]
---@return integer buf
function M.open(win, session, messages)
  local lines = M.render(session, messages)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.bo[buf].swapfile = false
  vim.bo[buf].bufhidden = "hide"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = true
  vim.bo[buf].readonly = false
  vim.bo[buf].modified = false

  if not win or not vim.api.nvim_win_is_valid(win) then
    win = vim.api.nvim_get_current_win()
  end
  vim.api.nvim_win_set_buf(win, buf)
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].modifiable = true
  vim.bo[buf].readonly = false
  vim.bo[buf].modified = false
  pcall(vim.api.nvim_win_set_cursor, win, { 1, 0 })
  return buf
end

return M
