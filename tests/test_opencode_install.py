"""Tests for the non-destructive OpenCode configuration installer."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


REPO_ROOT = Path(__file__).resolve().parent.parent
INSTALLER_PATH = REPO_ROOT / "config" / "opencode" / "install.py"


def load_installer():
    spec = importlib.util.spec_from_file_location("opencode_install", INSTALLER_PATH)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class TestOpenCodeInstall(unittest.TestCase):
    def setUp(self):
        self.mod = load_installer()

    def test_fresh_install_and_idempotent_rerun(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cfg = root / "config"
            bin_dir = root / "bin"

            self.mod.install(cfg, bin_dir)

            oc = json.loads((cfg / "opencode.json").read_text(encoding="utf-8"))
            self.assertEqual(
                oc["mcp"]["cua-driver"]["command"][0],
                str(bin_dir / "cua-driver-mcp-proxy"),
            )
            self.assertEqual(
                oc["mcp"]["playwright"]["command"][0],
                str(bin_dir / "playwright-mcp-win.sh"),
            )
            self.assertTrue((cfg / "AGENTS.md").is_file())
            self.assertTrue((cfg / "tui.json").is_file())
            self.assertTrue((cfg / "agents" / "Builder.md").is_file())
            self.assertTrue((cfg / "skills" / "spider-agent" / "SKILL.md").is_file())
            self.assertTrue((bin_dir / "cua-driver-mcp-proxy").stat().st_mode & 0o111)
            self.assertTrue((bin_dir / "playwright-mcp-win.sh").stat().st_mode & 0o111)

            # Mutate user config and confirm rerun preserves user customisations.
            oc["model"] = "custom/model"
            (cfg / "opencode.json").write_text(json.dumps(oc), encoding="utf-8")
            (cfg / "AGENTS.md").write_text("custom agents", encoding="utf-8")

            self.mod.install(cfg, bin_dir)

            oc_after = json.loads((cfg / "opencode.json").read_text(encoding="utf-8"))
            self.assertEqual(oc_after["model"], "custom/model")
            self.assertEqual((cfg / "AGENTS.md").read_text(encoding="utf-8"), "custom agents")


if __name__ == "__main__":
    unittest.main()
