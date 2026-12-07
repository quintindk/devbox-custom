#!/usr/bin/env python3
"""Restore the captured WSL setup without overwriting existing customisations."""

import argparse
import json
import os
from pathlib import Path
import shutil
import tempfile


SOURCE = Path(__file__).resolve().parent


def merge_defaults(defaults, current):
    if not isinstance(defaults, dict) or not isinstance(current, dict):
        return current
    merged = defaults.copy()
    for key, value in current.items():
        # Permission objects are ordered rules, not unordered defaults.
        merged[key] = merge_defaults(defaults[key], value) if key in defaults and key != "permission" else value
    return merged


def install(config_dir, bin_dir):
    # Preserve existing JSONC, symlinks or legacy config.json rather than shadowing or failing on reruns.
    has_legacy_config = (config_dir / "config.json").exists()
    configs = []
    for name in ("opencode.json", "tui.json"):
        destination = config_dir / name
        if name == "opencode.json" and has_legacy_config:
            print(f"Preserved legacy configuration (skipping {name}): {config_dir / 'config.json'}")
            continue
        if destination.is_symlink():
            print(f"Preserved existing symlink: {destination}")
            continue
        jsonc = destination.with_suffix(".jsonc")
        if jsonc.exists():
            print(f"Preserved existing JSONC configuration (skipping {name}): {jsonc}")
            continue
        defaults = json.loads((SOURCE / name).read_text())
        if name == "opencode.json":
            for server, wrapper in (
                ("cua-driver", "cua-driver-mcp-proxy"),
                ("playwright", "playwright-mcp-win.sh"),
            ):
                if server in defaults.get("mcp", {}):
                    defaults["mcp"][server]["command"][0] = str(bin_dir / wrapper)
        current = json.loads(destination.read_text()) if destination.exists() else {}
        if not isinstance(current, dict):
            raise ValueError(f"Expected a JSON object: {destination}")
        if name == "opencode.json" and destination.exists():
            # New agent overrides would bypass the user's inherited permissions.
            defaults.pop("agent", None)
        merged = merge_defaults(defaults, current)
        configs.append((destination, current, merged))

    for destination, current, merged in configs:
        if destination.exists() and current == merged:
            continue
        destination.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=destination.parent, delete=False) as tmp:
            temporary = Path(tmp.name)
            try:
                json.dump(merged, tmp, indent=2, ensure_ascii=False)
                tmp.write("\n")
                tmp.flush()
                if destination.exists():
                    temporary.chmod(destination.stat().st_mode & 0o777)
                temporary.replace(destination)
            finally:
                temporary.unlink(missing_ok=True)
        print(f"Added missing defaults: {destination}")

    files = [(SOURCE / "AGENTS.md", config_dir / "AGENTS.md")]
    files += [(path, config_dir / path.relative_to(SOURCE))
              for path in sorted((SOURCE / "agents").glob("*.md")) if path.is_file()]
    files += [(path, config_dir / path.relative_to(SOURCE))
              for path in sorted((SOURCE / "skills").rglob("*"))
              if path.is_file() and "__pycache__" not in path.parts]
    files += [(path, bin_dir / path.name) for path in sorted((SOURCE / "wrappers").iterdir())
              if path.is_file()]
    created = 0
    for source, destination in files:
        if destination.exists() or destination.is_symlink():
            if destination.is_symlink() or not destination.is_file() or source.read_bytes() != destination.read_bytes():
                print(f"Preserved existing file (differs): {destination}")
            continue
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
        destination.chmod(0o755 if source.parent.name == "wrappers" else 0o644)
        created += 1
    print(f"Installed {created} files. Existing values and files were preserved.")
    print("Quit and restart OpenCode to load restored configuration.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config-dir", type=Path,
                        default=Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "opencode")
    parser.add_argument("--bin-dir", type=Path, default=Path.home() / ".local" / "bin")
    args = parser.parse_args()
    try:
        install(args.config_dir.expanduser().absolute(), args.bin_dir.expanduser().absolute())
    except (OSError, ValueError) as error:
        parser.exit(1, f"OpenCode restore failed: {error}\n")


if __name__ == "__main__":
    main()
