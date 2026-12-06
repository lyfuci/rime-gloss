-- rime-gloss: show short target-language glosses beside candidates of any
-- input language. Loaded as lua_filter@*rime_gloss_filter.
--
-- Schema config (all optional):
--   rime_gloss/source:             input language of this schema's candidates (default zh)
--   rime_gloss/targets:            target languages the switch offers (default [en])
--   rime_gloss/default:            target shown when no gloss_* option is set
--                                  (a target code, "all" or "off"; default: first target)
--   rime_gloss/extra_dirs:         external / synced directories (list or string)
--   rime_gloss/extra_dicts/<pair>: additional byte-sorted TSV files for <pair> (list or string)
-- Switch options: gloss_off, gloss_<target> for each target, gloss_all.
--
-- For each <source>-<target> pair, earlier layers win:
--   in-memory: gloss/user_<pair>.tsv -> extra_dirs -> gloss/<pair>.tsv
--   on-disk:   gloss/dict/user_<pair>.tsv -> extra_dicts/<pair> -> extra_dirs -> gloss/dict/<pair>.tsv
-- Line format: text<TAB>gloss<TAB>part-of-speech (third column optional).
-- A gloss of "-" hides the word from lower layers.

local MAX_ONE = 42
local MAX_ALL = 96
local MAX_KEY = 64

local M = {}

local function data_dirs()
  local dirs = {}
  if rime_api then
    if rime_api.get_user_data_dir then dirs[#dirs + 1] = rime_api.get_user_data_dir() end
    if rime_api.get_shared_data_dir then dirs[#dirs + 1] = rime_api.get_shared_data_dir() end
  end
  if #dirs == 0 then dirs[1] = "" end
  return dirs
end

local function join(dir, rel)
  local sep = package.config:sub(1, 1)
  rel = rel:gsub("[/\\]", sep)
  if dir == "" then return rel end
  local last = dir:sub(-1)
  if last == "/" or last == "\\" then return dir .. rel end
  return dir .. sep .. rel
end

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function is_abs(path)
  return path:sub(1, 1) == "/" or path:sub(1, 1) == "\\" or path:match("^[A-Za-z]:[/\\]") ~= nil
end

local function norm_key(path)
  local sep = package.config:sub(1, 1)
  local p = path:gsub("[/\\]", sep)
  while #p > 1 and p:sub(-1) == sep and not (sep == "\\" and #p == 3 and p:sub(2, 2) == ":") do
    p = p:sub(1, -2)
  end
  if sep == "\\" then p = p:lower() end
  return p
end

local function expand_path(path, base_dir)
  path = trim(path or "")
  if path == "" then return nil end
  if path == "~" or path:sub(1, 2) == "~/" or path:sub(1, 2) == "~\\" then
    local home = os and os.getenv and os.getenv("HOME")
    if not home or home == "" then home = os and os.getenv and os.getenv("USERPROFILE") end
    if home and home ~= "" then
      path = path == "~" and home or join(home, path:sub(3))
    end
  end
  if not is_abs(path) and base_dir and base_dir ~= "" then
    path = join(base_dir, path)
  end
  local sep = package.config:sub(1, 1)
  return (path:gsub("[/\\]", sep))
end
M.expand_path = expand_path

-- text<TAB>gloss[<TAB>pos] -> text, gloss, pos (nil for comments and malformed lines)
local function parse_line(line)
  line = line:gsub("\r$", "")
  if line == "" or line:sub(1, 1) == "#" then return nil end
  local text, gloss, pos = line:match("^([^\t]+)\t([^\t]+)\t?([^\t]*)$")
  if not text then return nil end
  text, gloss, pos = trim(text), trim(gloss), trim(pos or "")
  if text == "" or gloss == "" then return nil end
  return text, gloss, pos
end
M.parse_line = parse_line

local function open_regular_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local _, err = f:read(1)
  if err then
    f:close()
    return nil
  end
  f:seek("set", 0)
  return f
end

local function load_tsv(path, into)
  local f = open_regular_file(path)
  if not f then return 0 end
  local n, first = 0, true
  for line in f:lines() do
    if first then
      line = line:gsub("^\xEF\xBB\xBF", "")
      first = false
    end
    local text, gloss, pos = parse_line(line)
    if text then
      into[text] = { gloss = gloss, pos = pos }
      n = n + 1
    end
  end
  f:close()
  return n
end

-- Byte-wise string order, independent of the C locale (Lua's < uses strcoll).
local function byte_less(a, b)
  local n = math.min(#a, #b)
  for i = 1, n do
    local x, y = a:byte(i), b:byte(i)
    if x ~= y then return x < y end
  end
  return #a < #b
end
M.byte_less = byte_less

-- Binary search a byte-sorted TSV file for an exact key without loading it.
-- Invariant: the matching line, if any, starts at an offset in [lo, hi).
local function search_sorted(path, key)
  local f = io.open(path, "rb")
  if not f then return nil end
  local lo, hi = 0, f:seek("end")
  local found
  while lo < hi do
    local mid = (lo + hi) // 2
    local start = 0
    if mid > 0 then
      -- The first line starting at or after mid.
      f:seek("set", mid - 1)
      f:read("l")
      start = f:seek()
    else
      f:seek("set", 0)
    end
    if start >= hi then
      hi = mid
    else
      local line = f:read("l")
      if not line then
        hi = mid
      else
        local k = line:match("^[^\t]*")
        if k == key then
          found = line
          break
        elseif byte_less(k, key) then
          lo = f:seek()
        else
          hi = mid
        end
      end
    end
  end
  f:close()
  if not found then return nil end
  local _, gloss, pos = parse_line(found)
  if not gloss then return nil end
  return { gloss = gloss, pos = pos }
end
M.search_sorted = search_sorted

local function clip(s, limit)
  if s == "" or #s <= limit then return s end
  -- Cut on bytes, then back up to a UTF-8 lead byte.
  local cut = limit
  while cut > 1 do
    local b = s:byte(cut)
    if b < 128 or b >= 192 then break end
    cut = cut - 1
  end
  return s:sub(1, cut - 1) .. "…"
end
M.clip = clip

local function format_entry(entry)
  if not entry then return "" end
  if entry.pos ~= "" then return entry.pos .. " " .. entry.gloss end
  return entry.gloss
end

local function add_dict(dicts, seen, path)
  if not path or path == "" then return end
  local key = norm_key(path)
  if seen[key] then return end
  local f = open_regular_file(path)
  if f then
    f:close()
    seen[key] = true
    dicts[#dicts + 1] = path
  end
end

-- Deduplicate extra directories and ignore any that duplicate Rime's own dirs.
local function unique_extra_dirs(dirs, extra_dirs)
  local seen, out = {}, {}
  for _, dir in ipairs(dirs) do
    if dir ~= "" then seen[norm_key(dir)] = true end
  end
  for _, dir in ipairs(extra_dirs or {}) do
    if dir and dir ~= "" then
      local key = norm_key(dir)
      if not seen[key] then
        seen[key] = true
        out[#out + 1] = dir
      end
    end
  end
  return out
end

-- One language pair: in-memory seed + user maps, and ordered on-disk dictionaries.
local function open_pair(source, target, dirs, extra_dirs, extra_dicts)
  local pair = source .. "-" .. target
  local extras = unique_extra_dirs(dirs, extra_dirs)
  local mem, n = {}, 0

  -- Seed lists: shared dir first, then user dir.
  for i = #dirs, 1, -1 do
    n = n + load_tsv(join(dirs[i], "gloss/" .. pair .. ".tsv"), mem)
  end
  -- Shared dir user overrides (if any), below extra_dirs and local user dir.
  for i = #dirs, 2, -1 do
    n = n + load_tsv(join(dirs[i], "gloss/user_" .. pair .. ".tsv"), mem)
  end
  -- Extra dirs in reverse order so earlier listed dir wins.
  for i = #extras, 1, -1 do
    for _, rel in ipairs({
      "gloss/" .. pair .. ".tsv",
      pair .. ".tsv",
      "gloss/user_" .. pair .. ".tsv",
      "user_" .. pair .. ".tsv",
    }) do
      n = n + load_tsv(join(extras[i], rel), mem)
    end
  end
  -- Local user overrides always have highest in-memory priority.
  if dirs[1] then
    n = n + load_tsv(join(dirs[1], "gloss/user_" .. pair .. ".tsv"), mem)
  end

  -- On-disk sorted dictionaries (checked in order; first hit wins).
  local dicts, seen_dicts = {}, {}
  if dirs[1] then
    add_dict(dicts, seen_dicts, join(dirs[1], "gloss/dict/user_" .. pair .. ".tsv"))
  end
  for _, path in ipairs(extra_dicts or {}) do
    add_dict(dicts, seen_dicts, path)
  end
  for _, dir in ipairs(extras) do
    for _, rel in ipairs({
      "dict/user_" .. pair .. ".tsv",
      "gloss/dict/user_" .. pair .. ".tsv",
      "dict/" .. pair .. ".tsv",
      "gloss/dict/" .. pair .. ".tsv",
    }) do
      add_dict(dicts, seen_dicts, join(dir, rel))
    end
  end
  if dirs[1] then
    add_dict(dicts, seen_dicts, join(dirs[1], "gloss/dict/" .. pair .. ".tsv"))
  end
  for i = 2, #dirs do
    add_dict(dicts, seen_dicts, join(dirs[i], "gloss/dict/user_" .. pair .. ".tsv"))
    add_dict(dicts, seen_dicts, join(dirs[i], "gloss/dict/" .. pair .. ".tsv"))
  end

  return { target = target, mem = mem, dict = dicts[1], dicts = dicts, size = n }
end
M.open_pair = open_pair

-- Katakana to hiragana (ア..ヶ -> あ..ゖ); dictionaries list kana readings in hiragana.
local function katakana_to_hiragana(text)
  if not text:find("\xE3[\x82\x83]") then return text end
  local ok, out = pcall(function()
    local cps = {}
    for _, cp in utf8.codes(text) do
      cps[#cps + 1] = (cp >= 0x30A1 and cp <= 0x30F6) and cp - 0x60 or cp
    end
    return utf8.char(table.unpack(cps))
  end)
  return ok and out or text
end
M.katakana_to_hiragana = katakana_to_hiragana

-- On a miss, a second lookup in a normalised form, per input language.
local FOLDS = {
  en = string.lower, -- candidates may be capitalised ("Hello")
  ja = katakana_to_hiragana, -- ネコ finds ねこ
}

-- A gloss of "-" hides the word from lower layers (for a wrong imported entry).
local HIDDEN = "-"

local function lookup(pair, text, fold)
  local hit = pair.mem[text]
  if not hit then
    local dicts = pair.dicts or (pair.dict and { pair.dict } or nil)
    if dicts then
      for _, path in ipairs(dicts) do
        hit = search_sorted(path, text)
        if hit then break end
      end
    end
  end
  if hit and hit.gloss == HIDDEN then return nil end
  if not hit and fold then
    local folded = fold(text)
    if folded ~= text then return lookup(pair, folded, nil) end
  end
  return hit
end
M.lookup = lookup

local function config_string(config, path)
  local ok, value = pcall(function() return config:get_string(path) end)
  if ok and type(value) == "string" and value ~= "" then return value end
  return nil
end

local function config_list(config, path)
  local ok, values = pcall(function()
    local list = config:get_list(path)
    if not list then return nil end
    local out = {}
    for i = 0, list.size - 1 do
      local item = list:get_value_at(i)
      if item and type(item.value) == "string" and item.value ~= "" then out[#out + 1] = item.value end
    end
    return out
  end)
  if ok and values and #values > 0 then return values end
  return nil
end

local function config_paths(config, path)
  local list = config_list(config, path)
  if list then return list end
  local one = config_string(config, path)
  if one then return { one } end
  return {}
end

-- The pairs to show now: none for off, every pair for all, otherwise one.
local function active_pairs(env)
  local ctx = env.engine.context
  if ctx:get_option("gloss_off") then return {} end
  if ctx:get_option("gloss_all") then return env.pairs end
  for _, pair in ipairs(env.pairs) do
    if ctx:get_option("gloss_" .. pair.target) then return { pair } end
  end
  if env.default == "off" then return {} end
  if env.default == "all" then return env.pairs end
  for _, pair in ipairs(env.pairs) do
    if pair.target == env.default then return { pair } end
  end
  return { env.pairs[1] }
end

local function apply_comment(cand, extra)
  if extra == "" then return end
  local old = cand.comment or ""
  local merged = old ~= "" and (old .. " | " .. extra) or extra
  cand.comment = merged
  if cand.get_genuine then
    local genuine = cand:get_genuine()
    if genuine then genuine.comment = merged end
  end
end

-- The gloss text for one candidate given the active pairs.
local function gloss_for(text, active, fold)
  if text == "" or #text > MAX_KEY or #active == 0 then return "" end
  if #active == 1 then
    return clip(format_entry(lookup(active[1], text, fold)), MAX_ONE)
  end
  local parts = {}
  for _, pair in ipairs(active) do
    local one = clip(format_entry(lookup(pair, text, fold)), MAX_ONE)
    if one ~= "" then parts[#parts + 1] = pair.target .. ": " .. one end
  end
  return clip(table.concat(parts, " · "), MAX_ALL)
end
M.gloss_for = gloss_for

local function filter(input, env)
  local active = active_pairs(env)
  for cand in input:iter() do
    if #active > 0 then
      apply_comment(cand, gloss_for(cand.text or "", active, env.fold))
    end
    yield(cand)
  end
end

local function init(env)
  local config = env.engine.schema.config
  local source = config_string(config, "rime_gloss/source") or "zh"
  local targets = config_list(config, "rime_gloss/targets") or { "en" }
  local dirs = data_dirs()
  local base_dir = dirs[1] or ""
  local extra_dirs = {}
  for _, raw in ipairs(config_paths(config, "rime_gloss/extra_dirs")) do
    local p = expand_path(raw, base_dir)
    if p then extra_dirs[#extra_dirs + 1] = p end
  end
  env.pairs = {}
  local summary = {}
  for _, target in ipairs(targets) do
    local pair_name = source .. "-" .. target
    local extra_dicts = {}
    for _, raw in ipairs(config_paths(config, "rime_gloss/extra_dicts/" .. pair_name)) do
      local p = expand_path(raw, base_dir)
      if p then extra_dicts[#extra_dicts + 1] = p end
    end
    local pair = open_pair(source, target, dirs, extra_dirs, extra_dicts)
    env.pairs[#env.pairs + 1] = pair
    local dict_desc = #pair.dicts == 0 and "no" or (#pair.dicts == 1 and "yes" or string.format("yes(%d)", #pair.dicts))
    summary[#summary + 1] = string.format("%s mem=%d dict=%s", pair_name, pair.size, dict_desc)
  end
  env.default = config_string(config, "rime_gloss/default") or targets[1]
  env.fold = FOLDS[source]
  if log then log.info("[rime-gloss] " .. table.concat(summary, "; ") .. " default=" .. env.default) end
end

M.init = init
M.func = filter
return M
