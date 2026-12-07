"""Offline validation suite for devbox-custom (Dev Box tasks catalog + WinGet DSC + workload.yaml)."""

from pathlib import Path
import json
import re
import shutil
import subprocess
import unittest


REPO_ROOT = Path(__file__).resolve().parent.parent
TASKS_DIR = REPO_ROOT / "Tasks"
DSC_DIR = REPO_ROOT / ".config"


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


class TestWinGetDscFiles(unittest.TestCase):
    def setUp(self):
        self.sys_path = DSC_DIR / "windows-system.dsc.yaml"
        self.usr_path = DSC_DIR / "windows-user.dsc.yaml"
        self.sys_data = load_yaml_via_yq(self.sys_path)
        self.usr_data = load_yaml_via_yq(self.usr_path)

    def test_dsc_schema_header_and_version(self):
        for path, data in ((self.sys_path, self.sys_data), (self.usr_path, self.usr_data)):
            with self.subTest(path=path.name):
                first_line = path.read_text(encoding="utf-8").splitlines()[0]
                self.assertEqual(
                    first_line,
                    "# yaml-language-server: $schema=https://aka.ms/configuration-dsc-schema/0.2",
                )
                props = data.get("properties", {})
                self.assertEqual(props.get("configurationVersion"), "0.2.0")
                self.assertGreater(len(props.get("resources", [])), 0)
                ids = [r["id"] for r in props["resources"] if "id" in r]
                self.assertEqual(len(ids), len(set(ids)), "Resource IDs must be unique")

    def test_system_vs_user_package_split(self):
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
        sys_pkgs = {
            r["settings"]["id"]
            for r in self.sys_data["properties"]["resources"]
            if r.get("resource") == "Microsoft.WinGet.DSC/WinGetPackage"
        }
        usr_pkgs = {
            r["settings"]["id"]
            for r in self.usr_data["properties"]["resources"]
            if r.get("resource") == "Microsoft.WinGet.DSC/WinGetPackage"
        }
        self.assertEqual(sys_pkgs & user_only_pkgs, set())
        self.assertEqual(usr_pkgs, user_only_pkgs)
        self.assertEqual(sys_pkgs & usr_pkgs, set(), "No package may appear in both DSC files")
        for r in self.sys_data["properties"]["resources"]:
            self.assertEqual(r.get("directives", {}).get("securityContext"), "elevated")
        for r in self.usr_data["properties"]["resources"]:
            self.assertNotEqual(r.get("directives", {}).get("securityContext"), "elevated")


class TestTaskCatalog(unittest.TestCase):
    def test_all_catalog_task_yamls_follow_devbox_schema(self):
        task_yamls = sorted(TASKS_DIR.glob("*/task.yaml"))
        self.assertEqual(
            [p.parent.name for p in task_yamls],
            ["configure-windows", "enable-wsl", "provision-wsl"],
        )
        for path in task_yamls:
            with self.subTest(task=path.parent.name):
                data = load_yaml_via_yq(path)
                self.assertEqual(str(data.get("$schema")), "1.0")
                self.assertEqual(data.get("name"), path.parent.name)
                self.assertRegex(data["name"], r"^[A-Za-z0-9][A-Za-z0-9._-]{2,62}$")
                self.assertTrue(data.get("description"))
                cmd = data.get("command", "")
                self.assertTrue(cmd)
                self.assertIsInstance(data.get("timeout"), int)
                self.assertIsInstance(data.get("rebootRequired"), bool)

                script_match = re.match(r"^\.\\([^\s]+)", cmd)
                self.assertIsNotNone(script_match, f"Expected relative PowerShell script in command: {cmd}")
                self.assertTrue((path.parent / script_match.group(1)).is_file())

                declared_params = set((data.get("parameters") or {}).keys())
                used_params = set(re.findall(r"\{\{\s*([A-Za-z0-9_]+)\s*\}\}", cmd))
                self.assertEqual(used_params, declared_params)
                for pname, pdef in (data.get("parameters") or {}).items():
                    self.assertIn(pdef.get("type"), {"string", "boolean", "number"}, pname)


class TestDevBoxManifests(unittest.TestCase):
    def test_workload_yaml_builtin_primitives_and_dsc_references(self):
        data = load_yaml_via_yq(REPO_ROOT / "workload.yaml")
        self.assertEqual(str(data.get("$schema")), "1.0")
        self.assertRegex(data.get("name", ""), r"^[A-Za-z0-9][A-Za-z0-9._-]{2,62}$")
        self.assertNotIn("image", data)

        allowed = {"~/winget", "~/powershell", "~/gitclone"}
        dsc_urls = []
        pwsh = shutil.which("pwsh")
        for section in ("tasks", "userTasks"):
            for idx, entry in enumerate(data[section]):
                with self.subTest(section=section, idx=idx, name=entry.get("name")):
                    self.assertIn(entry.get("name"), allowed)
                    self.assertTrue(entry.get("displayName"))
                    params = entry.get("parameters", {})
                    if entry["name"] == "~/winget":
                        self.assertIn("downloadUrl", params)
                        self.assertIn("configurationFile", params)
                        dsc_urls.append(params["downloadUrl"])
                    if entry["name"] == "~/powershell":
                        cmd = params.get("command", "")
                        self.assertTrue(cmd.strip())
                        self.assertNotIn('"', cmd, "Avoid double quotes in inline ~/powershell YAML")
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
                            self.assertEqual(res.returncode, 0, res.stderr)

        self.assertTrue(any(u.endswith("/.config/windows-system.dsc.yaml") for u in dsc_urls))
        self.assertTrue(any(u.endswith("/.config/windows-user.dsc.yaml") for u in dsc_urls))

    def test_devbox_catalog_yaml_matches_catalog_task_contracts(self):
        data = load_yaml_via_yq(REPO_ROOT / "devbox-catalog.yaml")
        self.assertEqual(str(data.get("$schema")), "1.0")
        self.assertNotIn("image", data)

        catalog_tasks = {
            p.parent.name: load_yaml_via_yq(p) for p in TASKS_DIR.glob("*/task.yaml")
        }
        invoked_custom = set()
        for section in ("tasks", "userTasks"):
            for entry in data[section]:
                name = entry["name"]
                if name.startswith("devbox-custom/"):
                    short = name.split("/", 1)[1]
                    invoked_custom.add(short)
                    self.assertIn(short, catalog_tasks)
                    valid_params = set((catalog_tasks[short].get("parameters") or {}).keys())
                    supplied = set((entry.get("parameters") or {}).keys())
                    self.assertTrue(
                        supplied.issubset(valid_params),
                        f"Unknown parameters for {name}: {supplied - valid_params}",
                    )
        self.assertEqual(invoked_custom, {"enable-wsl", "configure-windows", "provision-wsl"})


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
        sh_files = sorted((TASKS_DIR / "provision-wsl" / "scripts").glob("*.sh")) + [
            TASKS_DIR / "provision-wsl" / "files" / "opencode" / "wrappers" / "playwright-mcp-win.sh"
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
        tracked = subprocess.check_output(
            ["git", "-C", str(REPO_ROOT), "ls-files", "*.json"], text=True
        ).splitlines()
        self.assertGreater(len(tracked), 0)
        for rel in tracked:
            path = REPO_ROOT / rel
            with self.subTest(path=rel):
                raw = path.read_bytes()
                self.assertFalse(raw.startswith(b"\xef\xbb\xbf"), "JSON file must not contain UTF-8 BOM")
                json.loads(raw.decode("utf-8"))

    def test_shared_omp_theme_copies_match_byte_for_byte(self):
        win_theme = (TASKS_DIR / "configure-windows" / "files" / "one-dark.omp.json").read_bytes()
        wsl_theme = (TASKS_DIR / "provision-wsl" / "files" / "one-dark.omp.json").read_bytes()
        self.assertEqual(win_theme, wsl_theme)

    def test_no_crlf_line_endings_in_repo(self):
        tracked = subprocess.check_output(
            ["git", "-C", str(REPO_ROOT), "ls-files"], text=True
        ).splitlines()
        for rel in tracked:
            path = REPO_ROOT / rel
            if not path.is_file():
                continue
            raw = path.read_bytes()
            with self.subTest(path=rel):
                self.assertNotIn(b"\r\n", raw, "Repository files must use LF endings")

    def test_zshrc_has_no_hardcoded_node_version_or_secret_token(self):
        content = (TASKS_DIR / "provision-wsl" / "files" / "zshrc").read_text(encoding="utf-8")
        self.assertIn("$HOME/.nvm/current/bin", content)
        self.assertNotRegex(content, r"\.nvm/versions/node/v\d+")
        self.assertNotRegex(content, r'PLAYWRIGHT_MCP_EXTENSION_TOKEN\s*=\s*"[^"]+"')

    def test_no_unauthenticated_github_api_calls_in_tasks(self):
        for path in TASKS_DIR.rglob("*"):
            if not path.is_file() or path.suffix not in {".sh", ".ps1"}:
                continue
            text = path.read_text(encoding="utf-8")
            with self.subTest(path=str(path.relative_to(REPO_ROOT))):
                self.assertNotIn("api.github.com", text)

    def test_no_interactive_read_host_in_powershell_tasks(self):
        for path in TASKS_DIR.rglob("*.ps1"):
            text = path.read_text(encoding="utf-8")
            with self.subTest(path=str(path.relative_to(REPO_ROOT))):
                self.assertNotRegex(text, r"\bRead-Host\b")

    def test_wsl_invocations_use_exec_not_double_shell(self):
        text = (TASKS_DIR / "provision-wsl" / "main.ps1").read_text(encoding="utf-8")
        self.assertNotRegex(text, r"wsl\.exe[^\n]*\s--\s+bash\s+-c")
        self.assertNotIn("./devbox-custom/", text)
        self.assertIn("--exec /bin/bash", text)

    def test_sshd_post_quantum_hardening_present(self):
        text = (TASKS_DIR / "provision-wsl" / "scripts" / "phase-2.sh").read_text(encoding="utf-8")
        for needle in (
            "openssh-server",
            "mlkem768x25519-sha256",
            "sntrup761x25519-sha512",
            "chacha20-poly1305@openssh.com,aes256-gcm@openssh.com",
            "PasswordAuthentication no",
            "PermitRootLogin no",
            "ListenAddress 127.0.0.1",
            "sudo sshd -t",
            "ssh.socket",
        ):
            self.assertIn(needle, text)


if __name__ == "__main__":
    unittest.main()
