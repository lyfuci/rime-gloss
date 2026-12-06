-- Runs the filter against a mocked Rime environment: `lua5.4 tests/filter_test.lua`
-- (from the repository root). No Rime installation needed.

local sep = package.config:sub(1, 1)
package.path = "lua" .. sep .. "?.lua;" .. package.path

local failures, checks = 0, 0
local function check(cond, what)
  checks = checks + 1
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. what .. "\n")
  end
end
local function eq(actual, expected, what)
  check(actual == expected, string.format("%s: expected %q, got %q", what, tostring(expected), tostring(actual)))
end

-- Temporary user and shared data directories.
local function tmpdir()
  local path = os.tmpname()
  os.remove(path)
  assert(os.execute((sep == "\\" and "mkdir " or "mkdir -p ") .. path))
  return path
end
local user, shared = tmpdir(), tmpdir()
local function mkdirs(dir)
  os.execute((sep == "\\" and "mkdir " or "mkdir -p ") .. dir .. sep .. "gloss" .. sep .. "dict")
end
mkdirs(user)
mkdirs(shared)
local function write(dir, rel, text)
  local f = assert(io.open(dir .. sep .. rel:gsub("/", sep), "wb"))
  f:write(text)
  f:close()
end

rime_api = {
  get_user_data_dir = function() return user end,
  get_shared_data_dir = function() return shared end,
}
local G = require("rime_gloss_filter")

-- byte order, not locale order
check(G.byte_less("Z", "a"), "byte order puts upper case first")
check(G.byte_less("ab", "abc"), "prefix sorts first")
check(not G.byte_less("abc", "abc"), "equal is not less")
check(G.byte_less("学", "学习"), "UTF-8 prefix")

-- clip never cuts inside a UTF-8 sequence
local clipped = G.clip(string.rep("学", 20), 10)
check(utf8.len(clipped) ~= nil, "clip keeps valid UTF-8")
check(#clipped <= 10 + #"…", "clip limit")
eq(G.clip("short", 10), "short", "no clip when short")

-- parse_line
local t, g, p = G.parse_line("学习\tstudy\tv.\r")
eq(t .. "|" .. g .. "|" .. p, "学习|study|v.", "parse three columns with CR")
t, g, p = G.parse_line("学习\tstudy")
eq(p, "", "parse two columns")
eq(G.parse_line("# comment"), nil, "comments skipped")
eq(G.parse_line("broken"), nil, "malformed skipped")

-- search_sorted over a large byte-sorted file
local keys = {}
for i = 1, 5000 do keys[#keys + 1] = string.format("k%05d", i * 3) end
keys[#keys + 1] = "Apple"
keys[#keys + 1] = "apple"
keys[#keys + 1] = "学习"
keys[#keys + 1] = "学"
table.sort(keys, G.byte_less)
local lines = {}
for _, k in ipairs(keys) do lines[#lines + 1] = k .. "\tg-" .. k .. "\tn." end
local big = user .. sep .. "big.tsv"
write(user, "big.tsv", table.concat(lines, "\n") .. "\n")
local all_found = true
for _, k in ipairs(keys) do
  local hit = G.search_sorted(big, k)
  if not hit or hit.gloss ~= "g-" .. k then
    all_found = false
    io.stderr:write("missed " .. k .. "\n")
    break
  end
end
check(all_found, "every key of a 5004-line file is found")
eq(G.search_sorted(big, keys[1]).gloss, "g-" .. keys[1], "first key")
eq(G.search_sorted(big, keys[#keys]).gloss, "g-" .. keys[#keys], "last key")
for _, missing in ipairs({ "k00001", "k99999", "", "A", "zzz", "学习者", "k0" }) do
  eq(G.search_sorted(big, missing), nil, "absent key " .. missing)
end
eq(G.search_sorted(big, "学").gloss, "g-学", "UTF-8 key whose extension also exists")
write(user, "nolf.tsv", "a\tA\nb\tB")
eq(G.search_sorted(user .. sep .. "nolf.tsv", "b").gloss, "B", "last line without newline")
eq(G.search_sorted(user .. sep .. "missing.tsv", "a"), nil, "missing file")

-- Fixture data: zh-en dictionary, seed and user override; zh-ja seed; en-zh dictionary.
write(user, "gloss/dict/zh-en.tsv", "学习\tdict study\tv.\n电脑\tcomputer\tn.\n苹果\tapple (dict)\tn.\n键盘\tkeyboard\tn.\n")
write(shared, "gloss/zh-en.tsv", "# shared seed\n苹果\tapple (shared)\tn.\n")
write(user, "gloss/zh-en.tsv", "学习\tstudy/learn\tv.\n苹果\tapple (seed)\tn.\n")
write(user, "gloss/user_zh-en.tsv", "苹果\tapple (mine)\tn.\n电脑\t-\n")
write(user, "gloss/zh-ja.tsv", "学习\t学ぶ\t動\n")
write(shared, "gloss/dict/en-zh.tsv", "apple\t苹果\tn.\nstudy\t学习\tv.\n")

-- Mock engine with a config and a switch state.
local function engine(config, options)
  return {
    context = { get_option = function(_, name) return options[name] == true end },
    schema = { config = {
      get_string = function(_, path) return config[path] end,
      get_list = function(_, path)
        local values = config[path]
        if type(values) ~= "table" then return nil end
        return { size = #values, get_value_at = function(_, i) return { value = values[i + 1] } end }
      end,
    } },
  }
end
local function run(config, options, texts)
  local env = { engine = engine(config, options) }
  G.init(env)
  local cands = {}
  for _, text in ipairs(texts) do cands[#cands + 1] = { text = text, comment = "" } end
  local out = {}
  _G.yield = function(c) out[#out + 1] = c end
  G.func({ iter = function()
    local i = 0
    return function() i = i + 1; return cands[i] end
  end }, env)
  check(#out == #cands, "every candidate is yielded")
  local comments = {}
  for i, c in ipairs(out) do comments[c.text] = c.comment; check(c.text == texts[i], "text unchanged") end
  return comments
end

local zh = { ["rime_gloss/source"] = "zh", ["rime_gloss/targets"] = { "en", "ja" } }
local c = run(zh, { gloss_en = true }, { "学习", "苹果", "电脑", "没有", "键盘" })
eq(c["键盘"], "n. keyboard", "dictionary fills what the seed lacks")
eq(c["学习"], "v. study/learn", "seed beats dictionary")
eq(c["苹果"], "n. apple (mine)", "user beats seed beats shared seed")
eq(c["电脑"], "", "a user \"-\" hides the dictionary entry")
eq(c["没有"], "", "no entry, no comment")

c = run(zh, { gloss_ja = true }, { "学习", "电脑" })
eq(c["学习"], "動 学ぶ", "ja target")
eq(c["电脑"], "", "no ja entry")

c = run(zh, { gloss_all = true }, { "学习", "电脑" })
eq(c["学习"], "en: v. study/learn · ja: 動 学ぶ", "all targets labelled")
eq(c["电脑"], "", "hidden in all mode too")

c = run(zh, { gloss_off = true }, { "学习" })
eq(c["学习"], "", "off")

c = run(zh, {}, { "学习" })
eq(c["学习"], "v. study/learn", "no option set: first target")
c = run({ ["rime_gloss/source"] = "zh", ["rime_gloss/targets"] = { "en", "ja" }, ["rime_gloss/default"] = "ja" }, {}, { "学习" })
eq(c["学习"], "動 学ぶ", "configured default")
c = run({}, {}, { "学习" })
eq(c["学习"], "v. study/learn", "defaults: zh -> en")

local en = { ["rime_gloss/source"] = "en", ["rime_gloss/targets"] = { "zh" } }
c = run(en, { gloss_zh = true }, { "Apple", "study", "nothing" })
eq(c["Apple"], "n. 苹果", "English input folds case; shared dictionary")
eq(c["study"], "v. 学习", "English input")
eq(c["nothing"], "", "English miss")

-- Japanese input: katakana candidates fall back to the hiragana reading.
eq(G.katakana_to_hiragana("ネコ"), "ねこ", "katakana to hiragana")
eq(G.katakana_to_hiragana("コーヒー"), "こーひー", "long vowel mark kept")
eq(G.katakana_to_hiragana("猫ねこ"), "猫ねこ", "no katakana, unchanged")
write(user, "gloss/dict/ja-en.tsv", "ねこ\tcat\tn.\n猫\tcat\tn.\n")
local ja = { ["rime_gloss/source"] = "ja", ["rime_gloss/targets"] = { "en" } }
c = run(ja, { gloss_en = true }, { "猫", "ネコ", "イヌ" })
eq(c["猫"], "n. cat", "Japanese kanji")
eq(c["ネコ"], "n. cat", "katakana falls back to hiragana")
eq(c["イヌ"], "", "katakana miss")
c = run(zh, { gloss_en = true }, { "ネコ" })
eq(c["ネコ"], "", "no katakana folding for Chinese input")

-- Existing comments are kept.
local env = { engine = engine(zh, { gloss_en = true }) }
G.init(env)
local cand = { text = "学习", comment = "xuéxí" }
_G.yield = function() end
G.func({ iter = function() local done = false; return function() if done then return nil end; done = true; return cand end end }, env)
eq(cand.comment, "xuéxí | v. study/learn", "appends to an existing comment")

-- Long candidates (sentences) are skipped.
c = run(zh, { gloss_en = true }, { string.rep("学", 30) })
eq(c[string.rep("学", 30)], "", "long candidate skipped")

-- Helper to write a byte-sorted TSV file from an unsorted list of {key, gloss, pos}.
local function write_sorted(dir, rel, rows)
  local copy = {}
  for i, r in ipairs(rows) do copy[i] = r end
  table.sort(copy, function(a, b) return G.byte_less(a[1], b[1]) end)
  local out = {}
  for _, r in ipairs(copy) do
    out[#out + 1] = r[3] and (r[1] .. "\t" .. r[2] .. "\t" .. r[3]) or (r[1] .. "\t" .. r[2])
  end
  write(dir, rel, table.concat(out, "\n") .. "\n")
end

-- expand_path handles relative, POSIX absolute, Windows drive paths, and ~.
eq(G.expand_path("sub/dir", user), user .. sep .. "sub" .. sep .. "dir", "expand_path relative")
eq(G.expand_path("/abs/dir", user), (("/abs/dir"):gsub("[/\\]", sep)), "expand_path POSIX absolute")
eq(G.expand_path("G:/My Drive/rime-gloss", user), (("G:/My Drive/rime-gloss"):gsub("[/\\]", sep)), "expand_path Windows drive")
eq(G.expand_path("   ", user), nil, "expand_path blank")
local home = os.getenv("HOME") or os.getenv("USERPROFILE")
if home and home ~= "" then
  eq(G.expand_path("~/rime-gloss", user), (home:gsub("[/\\]+$", "") .. sep .. "rime-gloss"):gsub("[/\\]", sep), "expand_path tilde")
end

-- Zero-config gloss/dict/user_<pair>.tsv overlays gloss/dict/<pair>.tsv and supports "-" hiding.
write_sorted(user, "gloss/dict/zh-en.tsv", {
  { "学习", "dict study", "v." },
  { "电脑", "computer", "n." },
  { "苹果", "apple (dict)", "n." },
  { "键盘", "keyboard (base)", "n." },
  { "显示器", "monitor (base)", "n." },
  { "音箱", "speaker (base)", "n." },
})
write_sorted(user, "gloss/dict/user_zh-en.tsv", {
  { "键盘", "keyboard (user dict)", "n." },
  { "鼠标", "mouse (user dict)", "n." },
  { "显示器", "-" },
})
c = run(zh, { gloss_en = true }, { "学习", "苹果", "键盘", "鼠标", "显示器", "音箱" })
eq(c["学习"], "v. study/learn", "seed still beats user large dict")
eq(c["苹果"], "n. apple (mine)", "user small list still beats user large dict")
eq(c["键盘"], "n. keyboard (user dict)", "gloss/dict/user_<pair>.tsv beats gloss/dict/<pair>.tsv")
eq(c["鼠标"], "n. mouse (user dict)", "gloss/dict/user_<pair>.tsv adds new words")
eq(c["显示器"], "", "\"-\" in gloss/dict/user_<pair>.tsv hides base dict entry")
eq(c["音箱"], "n. speaker (base)", "miss in user large dict falls back to base dict")

-- "-" in user large dict does not fall through to case folding.
write_sorted(user, "gloss/dict/user_en-zh.tsv", {
  { "Apple", "-" },
})
c = run(en, { gloss_zh = true }, { "Apple", "apple", "study" })
eq(c["Apple"], "", "\"-\" in on-disk dict hides exact word without folding")
eq(c["apple"], "n. 苹果", "lowercase still falls back to shared dict")
eq(c["study"], "v. 学习", "other words unaffected")

-- External synced dirs (rime_gloss/extra_dirs) and stacked extra_dicts/<pair>.
local drive1, drive2 = tmpdir(), tmpdir()
os.execute((sep == "\\" and "mkdir " or "mkdir -p ") .. drive1 .. sep .. "dict")
os.execute((sep == "\\" and "mkdir " or "mkdir -p ") .. drive2 .. sep .. "gloss" .. sep .. "dict")
os.execute((sep == "\\" and "mkdir " or "mkdir -p ") .. user .. sep .. "rel_extra")

-- drive1 uses flat gloss layout (with UTF-8 BOM on user_zh-en.tsv).
write(drive1, "user_zh-en.tsv", "\xEF\xBB\xBF苹果\tapple (drive1)\tn.\n测试\ttest (drive1 user)\tn.\n共享\tshared (drive1 user)\tn.\n")
write(drive1, "zh-en.tsv", "测试\ttest (drive1 seed)\tn.\n工具\ttool (drive1 seed)\tn.\n")
write_sorted(drive1, "dict/zh-en.tsv", {
  { "键盘", "keyboard (drive1 dict)", "n." },
  { "网卡", "NIC (drive1 dict)", "n." },
  { "内存", "RAM (drive1 dict)", "n." },
  { "主板", "motherboard (drive1 dict)", "n." },
})
-- drive2 uses Rime-dir gloss/ layout and provides a new language pair zh-ko.
write(drive2, "gloss/zh-en.tsv", "共享\tshared (drive2)\tn.\n工具\ttool (drive2)\tn.\n同步\tsync (drive2)\tv.\n")
write_sorted(drive2, "gloss/dict/zh-en.tsv", {
  { "内存", "RAM (drive2 dict)", "n." },
  { "显卡", "GPU (drive2 dict)", "n." },
})
write_sorted(drive2, "gloss/dict/zh-ko.tsv", {
  { "学习", "학습", "名" },
})
-- Relative extra dir inside user_data_dir.
write(user, "rel_extra/zh-en.tsv", "相对\trelative (extra)\tadj.\n")

-- Explicit extra_dicts files (absolute + relative inside user_data_dir).
local extra_abs = drive1 .. sep .. "domain-zh-en.tsv"
write_sorted(drive1, "domain-zh-en.tsv", {
  { "键盘", "keyboard (extra1)", "n." },
  { "主板", "motherboard (extra1)", "n." },
  { "芯片", "chip (extra1)", "n." },
})
write_sorted(user, "gloss/dict/extra2-zh-en.tsv", {
  { "主板", "motherboard (extra2)", "n." },
  { "网卡", "NIC (extra2)", "n." },
  { "电源", "PSU (extra2)", "n." },
})

local layered = {
  ["rime_gloss/source"] = "zh",
  ["rime_gloss/targets"] = { "en", "ko" },
  ["rime_gloss/extra_dirs"] = { drive1, drive2, "rel_extra", drive1 .. "_offline", user, drive1 .. sep },
  ["rime_gloss/extra_dicts/zh-en"] = { extra_abs, "gloss/dict/extra2-zh-en.tsv", drive1 .. sep .. "missing.tsv", drive1 },
}
c = run(layered, { gloss_en = true }, {
  "苹果", "测试", "共享", "工具", "同步", "相对",
  "键盘", "主板", "网卡", "内存", "显卡", "芯片", "电源", "音箱",
})
eq(c["苹果"], "n. apple (mine)", "local user_zh-en.tsv beats extra_dirs")
eq(c["测试"], "n. test (drive1 user)", "drive1 user_zh-en.tsv (with BOM) beats drive1 seed")
eq(c["共享"], "n. shared (drive1 user)", "earlier extra_dir beats later extra_dir")
eq(c["工具"], "n. tool (drive1 seed)", "drive1 seed beats drive2 seed")
eq(c["同步"], "v. sync (drive2)", "drive2 gloss/<pair>.tsv layout loaded")
eq(c["相对"], "adj. relative (extra)", "relative extra_dir resolves against user_data_dir")
eq(c["键盘"], "n. keyboard (user dict)", "gloss/dict/user_zh-en.tsv beats extra_dicts and extra_dirs")
eq(c["主板"], "n. motherboard (extra1)", "extra_dicts[1] beats extra_dicts[2] and extra_dirs")
eq(c["网卡"], "n. NIC (extra2)", "extra_dicts[2] (relative) beats extra_dirs dict")
eq(c["内存"], "n. RAM (drive1 dict)", "drive1 dict beats drive2 dict")
eq(c["显卡"], "n. GPU (drive2 dict)", "drive2 gloss/dict/<pair>.tsv loaded")
eq(c["芯片"], "n. chip (extra1)", "extra_dicts[1] new entry")
eq(c["电源"], "n. PSU (extra2)", "extra_dicts[2] new entry")
eq(c["音箱"], "n. speaker (base)", "still falls back to base gloss/dict/zh-en.tsv")

-- New language pair served purely from extra_dirs.
c = run(layered, { gloss_ko = true }, { "学习" })
eq(c["学习"], "名 학습", "new pair from extra_dirs gloss/dict/zh-ko.tsv")

-- Single-string form for extra_dirs and extra_dicts/<pair> also works.
local single_cfg = {
  ["rime_gloss/source"] = "zh",
  ["rime_gloss/targets"] = { "en" },
  ["rime_gloss/extra_dirs"] = drive2,
  ["rime_gloss/extra_dicts/zh-en"] = extra_abs,
}
c = run(single_cfg, { gloss_en = true }, { "同步", "芯片", "显卡" })
eq(c["同步"], "v. sync (drive2)", "single-string extra_dirs works")
eq(c["芯片"], "n. chip (extra1)", "single-string extra_dicts/<pair> works")
eq(c["显卡"], "n. GPU (drive2 dict)", "single-string extra_dirs dict works")

-- Deduplication: pointing extra_dicts at an already-included dict doesn't duplicate it.
local pair_obj = G.open_pair("zh", "en", { user, shared }, { drive1, drive1 .. sep, user }, {
  user .. sep .. "gloss" .. sep .. "dict" .. sep .. "user_zh-en.tsv",
  extra_abs,
  extra_abs,
  drive1, -- directory must be ignored
})
eq(#pair_obj.dicts, 4, "dicts deduplicated and directory ignored (user_dict, extra_abs, drive1/dict, base_dict)")
eq(pair_obj.dict, pair_obj.dicts[1], "pair.dict stays highest-priority dict for compatibility")

os.execute((sep == "\\" and "rmdir /s /q " or "rm -rf ") .. user .. " " .. shared .. " " .. drive1 .. " " .. drive2)
if failures > 0 then
  io.stderr:write(string.format("%d of %d checks failed\n", failures, checks))
  os.exit(1)
end
print(string.format("filter_test: %d checks passed", checks))
