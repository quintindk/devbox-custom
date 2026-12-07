"""Offline validation suite for devbox-custom."""

from pathlib import Path
import json
import re
import shutil
import subprocess
import unittest


REPO_ROOT = Path(__file__).resolve().parent.parent


def load_yaml_via_yq(path: Path):
    yq = shutil.which("yq")
    if not yq:
        raise unittest.SkipTest("yq is not installed")
    res = subprocess.run(
        [yq, "-o=json", ".", str(path)],
        capture_output=True,
        text=True,
        check=True,
    )
    return json.loads(res.stdout)


class TestWorkloadYaml(unittest.TestCase):
    def setUp(self):
        self.workload_path = REPO_ROOT / "workload.yaml"
        self.data = load_yaml_via_yq(self.workload_path)

    def test_top_level_schema_and_name(self):
        self.assertEqual(str(self.data.get("$schema")), "1.0")
        name = self.data.get("name", "")
        self.assertRegex(name, r"^[A-Za-z0-9][A-Za-z0-9._-]{2,62}$")
        self.assertNotIn("image", self.data, "User customization workload.yaml must not declare image:")
        self.assertIsInstance(self.data.get("tasks"), list)
        self.assertIsInstance(self.data.get("userTasks"), list)
        self.assertGreater(len(self.data["tasks"]), 0)
        self.assertGreater(len(self.data["userTasks"]), 0)

    def test_builtin_tasks_use_tilde_prefix_and_display_name(self):
        allowed = {"~/winget", "~/powershell", "~/gitclone"}
        for section in ("tasks", "userTasks"):
            for idx, entry in enumerate(self.data[section]):
                with self.subTest(section=section, idx=idx, name=entry.get("name")):
                    self.assertIn(entry.get("name"), allowed)
                    self.assertTrue(entry.get("displayName"), "Every task should set displayName")
                    self.assertIsInstance(entry.get("parameters"), dict)

    def test_msix_and_user_packages_not_in_system_tasks(self):
        user_only_pkgs = {
            "Microsoft.PowerShell",
            "Microsoft.WindowsTerminal",
            "Microsoft.WSL",
            "JanDeDobbeleer.OhMyPosh",
            "Microsoft.VisualStudioCode",
            "Python.Python.3.12",
            "Microsoft.PowerToys",
            "GitHub.Copilot",
            "Microsoft.Sysinternals.PsTools",
        }
        system_pkgs = {
            t["parameters"]["package"]
            for t in self.data["tasks"]
            if t.get("name") == "~/winget"
        }
        user_pkgs = {
            t["parameters"]["package"]
            for t in self.data["userTasks"]
            if t.get("name") == "~/winget"
        }
        self.assertEqual(system_pkgs & user_only_pkgs, set())
        self.assertEqual(user_pkgs, user_only_pkgs)
        self.assertEqual(system_pkgs & user_pkgs, set(), "No package should be duplicated across tasks and userTasks")

    def test_inline_powershell_avoids_double_quotes_and_parses_cleanly(self):
        pwsh = shutil.which("pwsh")
        for section in ("tasks", "userTasks"):
            for idx, entry in enumerate(self.data[section]):
                if entry.get("name") != "~/powershell":
                    continue
                cmd = entry["parameters"].get("command", "")
                with self.subTest(section=section, idx=idx, displayName=entry.get("displayName")):
                    self.assertTrue(cmd.strip())
                    self.assertNotIn(
                        '"',
                        cmd,
                        "Inline ~/powershell commands in workload.yaml must use single quotes to avoid Dev Box escaping bugs",
                    )
                    if pwsh:
                        ps_check = (
                            "$errors = $null; $tokens = $null; "
                            "$code = [Console]::In.ReadToEnd(); "
                            "[void][System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$tokens, [ref]$errors); "
                            "if ($errors.Count -gt 0) { $errors | ForEach-Object { [Console]::Error.WriteLine($_.Message) }; exit 1 }"
                        )
                        res = subprocess.run(
                            [pwsh, "-NoProfile", "-Command", ps_check],
                            input=cmd,
                            capture_output=True,
                            text=True,
                        )
                        self.assertEqual(res.returncode, 0, f"PowerShell parse errors:\n{res.stderr}")


class TestScriptsAndConfigs(unittest.TestCase):
    def test_powershell_files_parse_cleanly(self):
        pwsh = shutil.which("pwsh")
        if not pwsh:
            self.skipTest("pwsh not available")
        ps_files = sorted(REPO_ROOT.rglob("*.ps1"))
        self.assertGreaterEqual(len(ps_files), 4)
        for path in ps_files:
            with self.subTest(path=str(path.relative_to(REPO_ROOT))):
                ps_check = (
                    "$errors = $null; $tokens = $null; "
                    f"[void][System.Management.Automation.Language.Parser]::ParseFile('{path}', [ref]$tokens, [ref]$errors); "
                    "if ($errors.Count -gt 0) { $errors | ForEach-Object { [Console]::Error.WriteLine($_.Message) }; exit 1 }"
                )
                res = subprocess.run([pwsh, "-NoProfile", "-Command", ps_check], capture_output=True, text=True)
                self.assertEqual(res.returncode, 0, f"{path}: {res.stderr}")

    def test_bash_scripts_pass_syntax_and_shellcheck(self):
        sh_files = sorted((REPO_ROOT / "scripts" / "wsl").glob("*.sh")) + [
            REPO_ROOT / "config" / "opencode" / "wrappers" / "playwright-mcp-win.sh"
        ]
        shellcheck = shutil.which("shellcheck")
        for path in sh_files:
            with self.subTest(path=str(path.relative_to(REPO_ROOT))):
                res = subprocess.run(["bash", "-n", str(path)], capture_output=True, text=True)
                self.assertEqual(res.returncode, 0, res.stderr)
                if shellcheck:
                    sc = subprocess.run([shellcheck, str(path)], capture_output=True, text=True)
                    self.assertEqual(sc.returncode, 0, sc.stdout + sc.stderr)

    def test_json_files_are_valid_utf8_no_bom(self):
        for path in sorted(REPO_ROOT.rglob("*.json")):
            with self.subTest(path=str(path.relative_to(REPO_ROOT))):
                raw = path.read_bytes()
                self.assertFalse(raw.startswith(b"\xef\xbb\xbf"), "JSON file must not contain UTF-8 BOM")
                json.loads(raw.decode("utf-8"))

    def test_no_crlf_line_endings_in_repo(self):
        for path in sorted(REPO_ROOT.rglob("*")):
            if not path.is_file() or ".git" in path.parts or "__pycache__" in path.parts:
                continue
            if path.name in {".env", ".envrc"}:
                continue
            raw = path.read_bytes()
            with self.subTest(path=str(path.relative_to(REPO_ROOT))):
                self.assertNotIn(b"\r\n", raw, "Repository files must use LF endings")

    def test_zshrc_has_no_hardcoded_node_version_or_secret_token(self):
        content = (REPO_ROOT / "config" / "zshrc").read_text(encoding="utf-8")
        self.assertIn("$HOME/.nvm/current/bin", content)
        self.assertNotRegex(content, r"\.nvm/versions/node/v\d+")
        self.assertNotRegex(content, r'PLAYWRIGHT_MCP_EXTENSION_TOKEN\s*=\s*"[^"]+"')

    def test_no_unauthenticated_github_api_calls_in_scripts(self):
        for path in list((REPO_ROOT / "scripts").rglob("*")):
            if not path.is_file():
                continue
            text = path.read_text(encoding="utf-8")
            with self.subTest(path=str(path.relative_to(REPO_ROOT))):
                self.assertNotIn(
                    "api.github.com",
                    text,
                    "Use releases/latest HTTP redirect instead of api.github.com to avoid shared-NAT rate limits",
                )

    def test_no_interactive_read_host_in_windows_scripts(self):
        for path in (REPO_ROOT / "scripts" / "windows").glob("*.ps1"):
            text = path.read_text(encoding="utf-8")
            with self.subTest(path=path.name):
                self.assertNotRegex(text, r"\bRead-Host\b")


if __name__ == "__main__":
    unittest.main()
