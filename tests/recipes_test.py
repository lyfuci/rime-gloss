#!/usr/bin/env python3
"""Verify /plum/ v1 (*.recipe.yaml) and /plum/ 2.0 (recipe.toml + catalog.toml) stay in sync."""

from __future__ import annotations

import re
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

ALLOWED_RECIPE_TOP = {"recipe", "install", "params", "steps"}
ALLOWED_RECIPE_META = {"id", "name", "description", "source", "build", "catalogs", "dependencies", "steps"}
ALLOWED_CATALOG_ENTRY = {"name", "description", "source", "catalogs", "dependencies", "install", "params", "steps"}
ALLOWED_INSTALL = {"source", "assets", "exclude"}


def yaml_section(text: str, name: str) -> list[str]:
    lines, inside = [], False
    for line in text.splitlines():
        if inside and line and not line[0].isspace() and line[0] != "#":
            break
        if inside:
            lines.append(line)
        elif line.startswith(name + ":"):
            inside = True
    return lines


def v1_recipe_files(name: str) -> list[str]:
    path = ROOT / (f"{name}.recipe.yaml" if name else "recipe.yaml")
    text = path.read_text(encoding="utf-8")
    rx = next((l.split("Rx:", 1)[1].strip().strip("'\"") for l in yaml_section(text, "recipe") if l.strip().startswith("Rx: ")), "")
    assert not name or rx == name, f"{path.name}: Rx {rx!r} does not match {name!r}"
    patterns = [l.strip().removeprefix("- ") for l in yaml_section(text, "install_files") if l.strip() and not l.strip().startswith("#")]
    patterns = [w for p in patterns for w in p.split()]
    assert patterns, f"{path.name}: no install_files"
    files = []
    for pattern in patterns:
        matched = sorted(str(m.relative_to(ROOT).as_posix()) for m in ROOT.glob(pattern) if m.is_file())
        assert matched, f"{path.name}: {pattern} matches no file"
        files += matched
    return sorted(set(files))


def glob_to_regex(pattern: str) -> re.Pattern[str]:
    """Mirror rime-plum's install.rs glob translation."""
    out = ["^"]
    i = 0
    while i < len(pattern):
        if pattern[i] == "*":
            if i + 1 < len(pattern) and pattern[i + 1] == "*":
                if i + 2 < len(pattern) and pattern[i + 2] == "/":
                    out.append("(?:.*/)?")
                    i += 3
                else:
                    out.append(".*")
                    i += 2
            else:
                out.append("[^/]*")
                i += 1
        elif pattern[i] == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(pattern[i]))
            i += 1
    out.append("$")
    return re.compile("".join(out))


def is_default_source(rel: str) -> bool:
    if "/" in rel:
        return False
    if rel.endswith(".yaml"):
        return not rel.endswith(".custom.yaml") and not rel.endswith(".recipe.yaml")
    if rel.endswith(".txt"):
        upper = rel.upper()
        return not (
            upper.startswith(("README", "LICENSE", "COPYING", "AUTHORS", "CHANGELOG"))
            or rel.lower() == "cmakelists.txt"
        )
    return False


def is_default_asset(rel: str) -> bool:
    if "/" in rel:
        return rel.split("/", 1)[0] in {"opencc", "lua"}
    return rel.endswith(".gram") or rel == "rime.lua"


def v2_installed_files(label: str, install: dict) -> tuple[list[str], list[str]]:
    unknown = set(install) - ALLOWED_INSTALL
    assert not unknown, f"{label}: unknown [install] keys {sorted(unknown)}"
    src_res = [glob_to_regex(p) for p in install.get("source", [])]
    asset_res = [glob_to_regex(p) for p in install.get("assets", [])]
    excl_res = [glob_to_regex(p) for p in install.get("exclude", [])]

    all_files = sorted(
        p.relative_to(ROOT).as_posix()
        for p in ROOT.rglob("*")
        if p.is_file() and not any(part.startswith(".") for part in p.relative_to(ROOT).parts)
    )
    sources, assets = [], []
    for rel in all_files:
        if rel in {"recipe.toml", "catalog.toml"} or rel.endswith(".recipe.toml"):
            continue
        if any(r.match(rel) for r in excl_res):
            continue
        if (any(r.match(rel) for r in src_res) if src_res else is_default_source(rel)):
            sources.append(rel)
            continue
        if (any(r.match(rel) for r in asset_res) if asset_res else is_default_asset(rel)):
            assets.append(rel)

    for key in ("source", "assets"):
        for pat in install.get(key, []):
            rx = glob_to_regex(pat)
            assert any(rx.match(rel) for rel in all_files), f"{label}: install.{key} pattern {pat!r} matches no file"
    return sorted(sources), sorted(assets)


def main() -> int:
    # 1. Root recipe.toml matches recipe.yaml.
    root_toml = tomllib.loads((ROOT / "recipe.toml").read_text(encoding="utf-8"))
    unknown_top = set(root_toml) - ALLOWED_RECIPE_TOP
    assert not unknown_top, f"recipe.toml: unknown top-level keys {sorted(unknown_top)}"
    unknown_meta = set(root_toml.get("recipe", {})) - ALLOWED_RECIPE_META
    assert not unknown_meta, f"recipe.toml: unknown [recipe] keys {sorted(unknown_meta)}"
    assert "install" in root_toml, "recipe.toml: missing [install]"
    v2_src, v2_assets = v2_installed_files("recipe.toml", root_toml["install"])
    assert sorted(v2_src + v2_assets) == v1_recipe_files(""), (
        f"recipe.toml {sorted(v2_src + v2_assets)} != recipe.yaml {v1_recipe_files('')}"
    )

    # 2. catalog.toml entries match every *.recipe.yaml 1-to-1.
    catalog = tomllib.loads((ROOT / "catalog.toml").read_text(encoding="utf-8"))
    assert set(catalog) == {"recipes"}, f"catalog.toml: unexpected top-level keys {sorted(catalog)}"
    recipes = catalog["recipes"]
    v1_names = sorted(p.name.removesuffix(".recipe.yaml") for p in ROOT.glob("*.recipe.yaml"))
    v2_names = sorted(recipes)
    assert v2_names == v1_names, f"catalog.toml recipes {v2_names} != *.recipe.yaml {v1_names}"

    for name in v1_names:
        entry = recipes[name]
        unknown = set(entry) - ALLOWED_CATALOG_ENTRY
        assert not unknown, f"catalog.toml [recipes.{name}]: unknown keys {sorted(unknown)}"
        assert "install" in entry, f"catalog.toml [recipes.{name}]: missing install table"
        src, assets = v2_installed_files(f"catalog.toml [recipes.{name}]", entry["install"])
        expected = v1_recipe_files(name)
        assert sorted(src + assets) == expected, (
            f"catalog.toml [recipes.{name}] produces src={src} assets={assets}, expected {expected}"
        )

    print(f"recipes_test: ok (recipe.toml + {len(v1_names)} catalog sub-recipes match v1)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
