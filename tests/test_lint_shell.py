import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
LINT_SCRIPT = REPO_ROOT / "scripts" / "lint-shell.sh"


def _make_executable(path: Path, content: str) -> Path:
    path.write_text(content, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return path


class ShellLintTests(unittest.TestCase):
    def test_repo_shell_scripts_pass_lint(self) -> None:
        result = subprocess.run(
            [str(LINT_SCRIPT)],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(
            result.returncode,
            0,
            msg=f"Expected clean repo scripts to pass lint.\nSTDOUT:\n{result.stdout}\nSTDERR:\n{result.stderr}",
        )
        self.assertIn("install-omarchy-plugin.sh", result.stdout)
        self.assertIn("scripts/lint-shell.sh", result.stdout)
        self.assertIn("scripts/sandbox/tomigarchy-sandbox.sh", result.stdout)
        self.assertNotIn("node_modules", result.stdout)
        self.assertNotIn("vendor/", result.stdout)

    def test_syntax_error_fails_with_diagnostic(self) -> None:
        with tempfile.TemporaryDirectory(prefix="tomigarchy-lint-syntax-") as tmp:
            bad_script = Path(tmp) / "broken.sh"
            bad_script.write_text("#!/usr/bin/env bash\nif [ 1 -eq 1 ]; then\n  echo missing fi\n", encoding="utf-8")

            result = subprocess.run(
                [str(LINT_SCRIPT), str(bad_script)],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(result.returncode, 0)
            combined = result.stdout + result.stderr
            self.assertIn("broken.sh", combined)

    def test_missing_shellcheck_is_reported_and_can_be_required(self) -> None:
        with tempfile.TemporaryDirectory(prefix="tomigarchy-lint-nosc-") as tmp:
            clean_script = Path(tmp) / "clean.sh"
            clean_script.write_text("#!/usr/bin/env bash\nset -euo pipefail\necho ok\n", encoding="utf-8")
            # Build a minimal PATH with core tools but no shellcheck
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            for tool in ("bash", "env", "find", "sort"):
                resolved = shutil.which(tool)
                self.assertIsNotNone(resolved, msg=f"Expected {tool} on PATH")
                os.symlink(resolved, bin_dir / tool)

            env = {**os.environ, "PATH": str(bin_dir)}
            env.pop("SHELLCHECK_REQUIRED", None)

            local_res = subprocess.run(
                [str(LINT_SCRIPT), str(clean_script)],
                cwd=REPO_ROOT,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(local_res.returncode, 0, msg=local_res.stdout + local_res.stderr)
            self.assertIn("shellcheck", (local_res.stdout + local_res.stderr).lower())

            required_res = subprocess.run(
                [str(LINT_SCRIPT), str(clean_script)],
                cwd=REPO_ROOT,
                env={**env, "SHELLCHECK_REQUIRED": "1"},
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(required_res.returncode, 0)
            self.assertIn("shellcheck", (required_res.stdout + required_res.stderr).lower())

    def test_shellcheck_invoked_when_available_and_propagates_warnings(self) -> None:
        with tempfile.TemporaryDirectory(prefix="tomigarchy-lint-sc-") as tmp:
            clean_script = Path(tmp) / "clean.sh"
            clean_script.write_text("#!/usr/bin/env bash\nset -euo pipefail\necho ok\n", encoding="utf-8")
            unused_script = Path(tmp) / "unused.sh"
            unused_script.write_text("#!/usr/bin/env bash\nUNUSED_VAR=1\necho ok\n", encoding="utf-8")

            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            args_log = Path(tmp) / "shellcheck-args.log"
            _make_executable(
                bin_dir / "shellcheck",
                f"""#!/usr/bin/env bash
printf '%s\\n' "$@" > "{args_log}"
for arg in "$@"; do
  if [[ "$arg" == *unused.sh ]]; then
    echo "$arg:2:1: warning: UNUSED_VAR appears unused. [SC2034]" >&2
    exit 1
  fi
done
exit 0
""",
            )

            env = {**os.environ, "PATH": f"{bin_dir}:{os.environ.get('PATH', '')}"}

            pass_res = subprocess.run(
                [str(LINT_SCRIPT), str(clean_script)],
                cwd=REPO_ROOT,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(pass_res.returncode, 0, msg=pass_res.stdout + pass_res.stderr)
            logged_args = args_log.read_text(encoding="utf-8").splitlines()
            self.assertIn("-S", logged_args)
            self.assertIn("warning", logged_args)
            self.assertIn(str(clean_script), logged_args)

            fail_res = subprocess.run(
                [str(LINT_SCRIPT), str(unused_script)],
                cwd=REPO_ROOT,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(fail_res.returncode, 0)
            self.assertIn("SC2034", fail_res.stdout + fail_res.stderr)


if __name__ == "__main__":
    unittest.main()
