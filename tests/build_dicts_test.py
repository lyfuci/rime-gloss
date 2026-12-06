#!/usr/bin/env python3
"""tools/build_dicts.py on small synthetic inputs in each format. No network."""

from __future__ import annotations

import gzip
import importlib.util
import io
import subprocess
import sys
import tempfile
import urllib.error
import zipfile
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "tools" / "build_dicts.py"

CEDICT = """# CC-CEDICT sample
學習 学习 [xue2 xi2] /to learn/to study/CL:個|个[ge4]/
張 张 [Zhang1] /surname Zhang/
張 张 [zhang1] /to open up/to spread/CL:個|个[ge4]/
个 个 [ge4] /variant of 個|个[ge4]/
電腦 电脑 [dian4 nao3] /computer/CL:臺|台[tai2]/
"""

JMDICT = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE JMdict [
<!ELEMENT JMdict (entry*)>
<!ENTITY n "noun (common) (futsuumeishi)">
<!ENTITY v5m "Godan verb with 'mu' ending">
<!ENTITY int "interjection (kandoushi)">
<!ENTITY uk "word usually written using kana alone">
]>
<JMdict>
<entry><k_ele><keb>学ぶ</keb><ke_pri>ichi1</ke_pri></k_ele><r_ele><reb>まなぶ</reb><re_pri>ichi1</re_pri></r_ele>
<sense><pos>&v5m;</pos><gloss>to study</gloss><gloss>to learn</gloss></sense></entry>
<entry><k_ele><keb>橋</keb><ke_pri>news1</ke_pri></k_ele><r_ele><reb>はし</reb><re_pri>news1</re_pri></r_ele>
<sense><pos>&n;</pos><gloss>bridge</gloss></sense></entry>
<entry><k_ele><keb>嘴</keb></k_ele><r_ele><reb>はし</reb></r_ele>
<sense><pos>&n;</pos><misc>&uk;</misc><gloss>beak</gloss></sense></entry>
<entry><k_ele><keb>端</keb></k_ele><r_ele><reb>はし</reb></r_ele>
<sense><pos>&n;</pos><gloss>end (e.g. of street)</gloss></sense></entry>
<entry><k_ele><keb>有難う</keb></k_ele><r_ele><reb>ありがとう</reb><re_pri>spec1</re_pri></r_ele>
<sense><pos>&int;</pos><misc>&uk;</misc><gloss>thank you</gloss></sense></entry>
</JMdict>
"""

ECDICT = """word,phonetic,definition,translation,pos,collins,oxford,tag,bnc,frq,exchange,detail,audio
apple,'æpl,n. fruit,n. 苹果\\n[医] 苹果,,5,1,zk gk,1000,900,,,
study,'stʌdi,,vt. 学习；研究\\nn. 学习,,5,1,zk,500,400,,,
obscureword,,,n. 罕见词,,0,0,,90000,90000,,,
taken,,,a. 被占用的,,0,0,,0,30000,,,
"""

TSV = "# my words\nzebra\tmy zebra\tn.\napple\tmy apple\tn.\n"


def run(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True, text=True)


def read(path: Path) -> dict[str, tuple[str, ...]]:
    lines = path.read_bytes().split(b"\n")
    assert lines[-1] == b"", "ends with a newline"
    keys = [line.split(b"\t", 1)[0] for line in lines[:-1]]
    assert keys == sorted(keys) and len(keys) == len(set(keys)), f"{path.name} is byte-sorted and unique"
    return {line.split("\t")[0]: tuple(line.split("\t")[1:]) for line in path.read_text(encoding="utf-8").splitlines()}


with tempfile.TemporaryDirectory() as tmp:
    t = Path(tmp)
    (t / "cedict.txt.gz").write_bytes(gzip.compress(CEDICT.encode()))
    (t / "JMdict_e.gz").write_bytes(gzip.compress(JMDICT.encode()))
    with zipfile.ZipFile(t / "ecdict.zip", "w") as z:
        z.writestr("ecdict.csv", ECDICT)
    (t / "mine.tsv").write_text(TSV, encoding="utf-8")
    config = t / "dicts.toml"
    config.write_text(f"""
[[source]]
name = "cc-cedict"
pair = "zh-en"
format = "cedict"
url = "{t / 'cedict.txt.gz'}"
license = "CC BY-SA 4.0"
attribution = "CC-CEDICT"

[[source]]
name = "jmdict"
pair = "ja-en"
format = "jmdict"
url = "{t / 'JMdict_e.gz'}"
license = "CC BY-SA 4.0"

[[source]]
name = "mine"
pair = "en-zh"
format = "tsv"
url = "{t / 'mine.tsv'}"
license = "mine"

[[source]]
name = "ecdict"
pair = "en-zh"
format = "ecdict"
url = "{t / 'ecdict.zip'}"
license = "MIT"
""", encoding="utf-8")
    out = t / "out"
    result = run("--config", str(config), "--out", str(out), "--cache", str(t / "cache"))
    assert result.returncode == 0, result.stderr

    zh = read(out / "zh-en.tsv")
    assert zh["学习"] == ("to learn; to study",), zh["学习"]
    assert zh["學習"] == zh["学习"], "traditional form is a key too"
    assert zh["张"] == ("to open up; to spread",), "a common word beats the surname entry"
    assert zh["个"] == ("variant of 個|个[ge4]",), "a sense list of only skipped senses keeps the first"
    assert zh["电脑"] == ("computer",), "classifier senses dropped"

    ja = read(out / "ja-en.tsv")
    assert ja["学ぶ"] == ("to study; to learn", "v."), ja["学ぶ"]
    assert ja["まなぶ"] == ja["学ぶ"]
    assert ja["はし"] == ("bridge", "n."), "the common word wins a shared reading over a rarer kana word"
    assert ja["端"] == ("end", "n."), "parentheticals dropped"
    assert ja["ありがとう"] == ("thank you", "int."), "kana word"

    en = read(out / "en-zh.tsv")
    assert en["apple"] == ("my apple", "n."), "first listed source wins"
    assert en["zebra"] == ("my zebra", "n.")
    assert en["study"] == ("学习; 研究", "v."), en["study"]
    assert "obscureword" not in en, "rare words outside the frequency limit are dropped"
    assert en["taken"] == ("被占用的", "adj."), "within the modern-corpus limit"

    sources = (out / "SOURCES.md").read_text(encoding="utf-8")
    for name in ("cc-cedict", "jmdict", "mine", "ecdict"):
        assert f"| {name} |" in sources, name
    assert "- **cc-cedict** (zh-en): CC-CEDICT" in sources

    # Rebuilding one pair keeps the manifest rows of the others.
    result = run("--config", str(config), "--out", str(out), "--cache", str(t / "cache"), "--only", "zh-en")
    assert result.returncode == 0, result.stderr
    sources = (out / "SOURCES.md").read_text(encoding="utf-8")
    assert sources.count("| cc-cedict |") == 1 and "| jmdict |" in sources and "| ecdict |" in sources, sources

    # --url replaces one source's location; unknown names and plain HTTP are refused.
    other = t / "other.tsv"
    other.write_text("你好\thi there\tint.\n", encoding="utf-8")
    config2 = t / "tsv.toml"
    config2.write_text(f'[[source]]\nname = "a"\npair = "zh-en"\nformat = "tsv"\nurl = "{t / "missing.tsv"}"\nlicense = "x"\n', encoding="utf-8")
    result = run("--config", str(config2), "--out", str(t / "out2"), "--url", f"a={other}")
    assert result.returncode == 0, result.stderr
    assert read(t / "out2" / "zh-en.tsv") == {"你好": ("hi there", "int.")}
    assert run("--config", str(config2), "--out", str(t / "out2"), "--url", f"nope={other}").returncode != 0
    assert run("--config", str(config2), "--out", str(t / "out2"), "--url", "a=http://example.invalid/x.tsv").returncode != 0

    # --rime-dir writes into <dir>/gloss/dict.
    result = run("--config", str(config2), "--rime-dir", str(t / "Rime"), "--url", f"a={other}")
    assert result.returncode == 0 and (t / "Rime" / "gloss" / "dict" / "zh-en.tsv").exists(), result.stderr

    # --tsv + --out-file packs raw unsorted TSVs directly without SOURCES.md.
    raw1 = t / "raw1.tsv"
    raw1.write_bytes(b"\xef\xbb\xbf# comment\r\n\xe7\x94\xb5\xe8\x84\x91\t-\r\n\xe5\xad\xa6\xe4\xb9\xa0\tstudy (1)\tv.\r\n\xe5\xad\xa6\xe4\xb9\xa0\tstudy (dup)\tv.\r\n")
    raw2 = t / "raw2.tsv.gz"
    raw2.write_bytes(gzip.compress("学习\tstudy (2)\tv.\n键盘\tkeyboard\tn.\n".encode("utf-8")))
    packed = t / "packed" / "user_zh-en.tsv"
    result = run("--tsv", str(raw1), "--tsv", str(raw2), "--out-file", str(packed), "--cache", str(t / "cache"))
    assert result.returncode == 0, result.stderr
    assert not (t / "packed" / "SOURCES.md").exists(), "--tsv does not write SOURCES.md"
    assert read(packed) == {"学习": ("study (1)", "v."), "电脑": ("-",), "键盘": ("keyboard", "n.")}

    # validate_tsv.py --dict / --seed validates external files.
    validate = ROOT / "tools" / "validate_tsv.py"
    v_ok = subprocess.run([sys.executable, str(validate), "--dict", str(packed)], capture_output=True, text=True)
    assert v_ok.returncode == 0, v_ok.stdout + v_ok.stderr
    v_bad = subprocess.run([sys.executable, str(validate), "--dict", str(raw1)], capture_output=True, text=True)
    assert v_bad.returncode != 0, "unsorted TSV with BOM/CR/comments must fail --dict validation"
    seed_ok = t / "ext-seed.tsv"
    seed_ok.write_text("# mine\n学习\tstudy\tv.\n", encoding="utf-8")
    v_seed = subprocess.run([sys.executable, str(validate), "--seed", str(seed_ok)], capture_output=True, text=True)
    assert v_seed.returncode == 0, v_seed.stdout + v_seed.stderr

    # Invalid flag combinations for --tsv / --out-file are rejected.
    assert run("--tsv", str(raw1)).returncode != 0
    assert run("--out-file", str(packed)).returncode != 0
    assert run("--tsv", str(raw1), "--out-file", str(packed), "--only", "zh-en").returncode != 0
    assert run("--tsv", str(raw1), "--out-file", str(packed), "--config", str(config2)).returncode != 0
    assert run("--tsv", "http://example.invalid/raw.tsv", "--out-file", str(packed)).returncode != 0

    # fetch() retries transient network timeouts/5xx errors and caches the result,
    # without retrying non-retryable 4xx errors.
    def test_fetch_retries(retry_cache: Path) -> None:
        spec = importlib.util.spec_from_file_location("build_dicts", SCRIPT)
        assert spec is not None and spec.loader is not None
        build_dicts = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(build_dicts)

        class FakeResponse(io.BytesIO):
            def __enter__(self) -> "FakeResponse":
                return self

            def __exit__(self, *args: object) -> None:
                self.close()

        transient_calls = 0

        def flaky_urlopen(request: object, timeout: int = 0) -> FakeResponse:
            nonlocal transient_calls
            transient_calls += 1
            if transient_calls == 1:
                raise TimeoutError("timed out")
            if transient_calls == 2:
                raise urllib.error.HTTPError("https://example.invalid/a", 503, "Service Unavailable", {}, None)
            return FakeResponse(b"ok-bytes")

        with mock.patch.object(build_dicts.urllib.request, "urlopen", side_effect=flaky_urlopen):
            got = build_dicts.fetch("https://example.invalid/a", retry_cache, attempts=3, retry_delay=0)
            assert got == b"ok-bytes" and transient_calls == 3
            # Second call hits cache without calling urlopen again.
            assert build_dicts.fetch("https://example.invalid/a", retry_cache, attempts=3, retry_delay=0) == b"ok-bytes"
            assert transient_calls == 3

        not_found_calls = 0

        def not_found_urlopen(request: object, timeout: int = 0) -> FakeResponse:
            nonlocal not_found_calls
            not_found_calls += 1
            raise urllib.error.HTTPError("https://example.invalid/missing", 404, "Not Found", {}, None)

        with mock.patch.object(build_dicts.urllib.request, "urlopen", side_effect=not_found_urlopen):
            try:
                build_dicts.fetch("https://example.invalid/missing", retry_cache, attempts=3, retry_delay=0)
                raise AssertionError("expected 404 HTTPError")
            except urllib.error.HTTPError as exc:
                assert exc.code == 404 and not_found_calls == 1

    test_fetch_retries(t / "retry-cache")

print("build_dicts_test: ok")
