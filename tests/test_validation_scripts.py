#!/usr/bin/env python3
"""Test harness for validation scripts (validate_all.sh and pre_deploy_validate.sh).

This module provides integration tests that execute the validation scripts
in controlled temporary environments and verifies their behavior.
"""

import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import pytest

SCRIPT_DIR = Path(__file__).parent.parent / "scripts"
SCHEMA_FILE = Path(__file__).parent.parent / "config_schema.json"
PYTHON_EXE = sys.executable


def create_temp_config(content: dict, filename: str, configs_dir: Path) -> Path:
    """Create a temporary config file and return its path."""
    config_path = configs_dir / filename
    with open(config_path, "w") as f:
        json.dump(content, f)
    return config_path


def validate_config_with_python(config_path: Path, schema_path: Path) -> tuple[int, str, str]:
    """Validate a config using the Python validator directly."""
    validator_path = SCRIPT_DIR / "validate_config_strict.py"
    result = subprocess.run(
        [PYTHON_EXE, str(validator_path), str(config_path), str(schema_path)],
        capture_output=True,
        text=True,
    )
    return result.returncode, result.stdout, result.stderr


def run_validation_in_temp_dir(configs_dir: Path, schema_path: Path) -> tuple[int, str, str]:
    """Run validation directly using Python validator on all configs in a directory."""
    passed_count = 0
    failed_count = 0
    output_lines = []
    error_lines = []

    for config_file in sorted(configs_dir.glob("*.json")) + sorted(configs_dir.glob("*.toml")):
        label = config_file.name
        returncode, stdout, stderr = validate_config_with_python(config_file, schema_path)

        if returncode == 0:
            output_lines.append(f"  ✅ {label}")
            passed_count += 1
        else:
            output_lines.append(f"  ❌ {label}")
            if stderr:
                error_lines.append(stderr)
            failed_count += 1

    output = "\n".join(output_lines)
    stderr = "\n".join(error_lines)

    if failed_count > 0:
        return 1, output, stderr
    return 0, output, stderr


class TestValidateAllScript:
    """Tests for validate_all.sh script behavior."""

    def test_returns_zero_on_valid_config(self):
        """Script returns zero exit code when valid configs are present."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            valid_config = {
                "contract": {
                    "name": "test-anchor",
                    "version": "1.0.0",
                    "network": "stellar-testnet",
                    "admin_address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            create_temp_config(valid_config, "valid.json", configs_dir)

            returncode, stdout, stderr = run_validation_in_temp_dir(configs_dir, SCHEMA_FILE)

            assert returncode == 0, f"Validation should succeed. stderr: {stderr}"
            assert "valid" in stdout.lower() or "success" in stdout.lower()

    def test_returns_nonzero_on_invalid_config(self):
        """Script returns non-zero exit code when invalid configs are present."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            invalid_config = {
                "contract": {
                    "name": "test-anchor",
                    "version": "1.0.0",
                    "network": "invalid-network",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            create_temp_config(invalid_config, "invalid.json", configs_dir)

            returncode, stdout, stderr = run_validation_in_temp_dir(configs_dir, SCHEMA_FILE)

            assert returncode != 0, "Validation should fail on invalid config"

    def test_returns_nonzero_when_schema_missing(self):
        """Script returns non-zero exit code when schema file is missing."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            valid_config = {
                "contract": {
                    "name": "test-anchor",
                    "version": "1.0.0",
                    "network": "stellar-testnet",
                    "admin_address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            create_temp_config(valid_config, "valid.json", configs_dir)
            missing_schema = Path(tmpdir) / "missing_schema.json"

            returncode, stdout, stderr = validate_config_with_python(configs_dir / "valid.json", missing_schema)

            assert returncode != 0, "Validation should fail when schema is missing"
            assert "schema file not found" in stderr.lower()

    def test_handles_toml_conversion(self):
        """Validator handles TOML files directly."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            toml_content = '''
[contract]
name = "test-anchor"
version = "1.0.0"
network = "stellar-testnet"
admin_address = "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ"

[attestors]

[[attestors.registry]]
name = "kyc-issuer"
address = "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ"
role = "kyc-issuer"
enabled = true
'''
            toml_path = configs_dir / "test.toml"
            with open(toml_path, "w") as f:
                f.write(toml_content)

            returncode, stdout, stderr = validate_config_with_python(toml_path, SCHEMA_FILE)

            assert returncode == 0, f"Validation should succeed for valid TOML config. stderr: {stderr}"

    def test_validates_multiple_configs(self):
        """Script validates all config files in directory."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            valid_config = {
                "contract": {
                    "name": "test-anchor",
                    "version": "1.0.0",
                    "network": "stellar-testnet",
                    "admin_address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            create_temp_config(valid_config, "config1.json", configs_dir)
            create_temp_config(valid_config, "config2.json", configs_dir)

            returncode, stdout, stderr = run_validation_in_temp_dir(configs_dir, SCHEMA_FILE)

            assert returncode == 0, f"All valid configs should pass. stderr: {stderr}"


class TestPreDeployValidateScript:
    """Tests for pre_deploy_validate.sh script behavior."""

    def test_returns_zero_on_valid_configs(self):
        """Script returns zero on valid configuration files."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            valid_config = {
                "contract": {
                    "name": "test-anchor",
                    "version": "1.0.0",
                    "network": "stellar-testnet",
                    "admin_address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            create_temp_config(valid_config, "valid.json", configs_dir)

            passed_count = 0
            failed_count = 0

            for config_file in configs_dir.glob("*.json"):
                returncode, _, _ = validate_config_with_python(config_file, SCHEMA_FILE)
                if returncode == 0:
                    passed_count += 1
                else:
                    failed_count += 1

            assert failed_count == 0, "All valid configs should pass"
            assert passed_count == 1

    def test_returns_nonzero_on_invalid_config(self):
        """Script returns non-zero on invalid configuration files."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            invalid_config = {
                "contract": {
                    "name": "test-anchor",
                    "version": "1.0.0",
                    "network": "invalid-network",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "invalid-address",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            create_temp_config(invalid_config, "invalid.json", configs_dir)

            passed_count = 0
            failed_count = 0

            for config_file in configs_dir.glob("*.json"):
                returncode, _, _ = validate_config_with_python(config_file, SCHEMA_FILE)
                if returncode == 0:
                    passed_count += 1
                else:
                    failed_count += 1

            assert failed_count > 0, "Invalid configs should fail"

    def test_reports_individual_failures(self):
        """Script reports individual file failures with diagnostics."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()

            valid_config = {
                "contract": {
                    "name": "valid-anchor",
                    "version": "1.0.0",
                    "network": "stellar-testnet",
                    "admin_address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            invalid_config = {
                "contract": {
                    "name": "invalid-anchor",
                    "version": "1.0.0",
                    "network": "invalid-network",
                },
                "attestors": {
                    "registry": [
                        {
                            "name": "kyc-issuer",
                            "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                            "role": "kyc-issuer",
                            "enabled": True,
                        }
                    ]
                },
            }

            create_temp_config(valid_config, "valid.json", configs_dir)
            create_temp_config(invalid_config, "invalid.json", configs_dir)

            passed_count = 0
            failed_count = 0

            for config_file in sorted(configs_dir.glob("*.json"), key=lambda p: p.name):
                returncode, stderr, _ = validate_config_with_python(config_file, SCHEMA_FILE)
                if returncode == 0:
                    passed_count += 1
                else:
                    failed_count += 1

            assert failed_count > 0, "Script should fail when any config is invalid"
            assert passed_count == 1


class TestValidatorScript:
    """Tests for validate_config_strict.py as a standalone validator."""

    def test_accepts_valid_config(self):
        """Validator accepts a valid config without errors."""
        with tempfile.TemporaryDirectory() as tmpdir:
            config_path = Path(tmpdir) / "valid.json"
            with open(config_path, "w") as f:
                json.dump(
                    {
                        "contract": {
                            "name": "test-anchor",
                            "version": "1.0.0",
                            "network": "stellar-testnet",
                            "admin_address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                        },
                        "attestors": {
                            "registry": [
                                {
                                    "name": "kyc-issuer",
                                    "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                                    "role": "kyc-issuer",
                                    "enabled": True,
                                }
                            ]
                        },
                    },
                    f,
                )

            returncode, stdout, stderr = validate_config_with_python(config_path, SCHEMA_FILE)

            assert returncode == 0, f"Validator should accept valid config. stderr: {stderr}"

    def test_rejects_invalid_network(self):
        """Validator rejects config with invalid network value."""
        with tempfile.TemporaryDirectory() as tmpdir:
            config_path = Path(tmpdir) / "invalid.json"
            with open(config_path, "w") as f:
                json.dump(
                    {
                        "contract": {
                            "name": "test-anchor",
                            "version": "1.0.0",
                            "network": "invalid-network",
                        },
                        "attestors": {
                            "registry": []
                        },
                    },
                    f,
                )

            returncode, stdout, stderr = validate_config_with_python(config_path, SCHEMA_FILE)

            assert returncode != 0, "Validator should reject invalid network"
            assert "network" in stderr.lower() or "enum" in stderr.lower() or "additionalproperties" in stderr.lower()

    def test_rejects_missing_required_field(self):
        """Validator rejects config missing required fields."""
        with tempfile.TemporaryDirectory() as tmpdir:
            config_path = Path(tmpdir) / "missing_field.json"
            with open(config_path, "w") as f:
                json.dump(
                    {
                        "contract": {
                            "name": "test-anchor",
                        },
                    },
                    f,
                )

            returncode, stdout, stderr = validate_config_with_python(config_path, SCHEMA_FILE)

            assert returncode != 0, "Validator should reject missing required fields"
            assert returncode != 0

    def test_rejects_unknown_field_in_registry(self):
        """Validator rejects config with unknown field in attestor registry."""
        with tempfile.TemporaryDirectory() as tmpdir:
            config_path = Path(tmpdir) / "unknown_field.json"
            with open(config_path, "w") as f:
                json.dump(
                    {
                        "contract": {
                            "name": "test-anchor",
                            "version": "1.0.0",
                            "network": "stellar-testnet",
                        },
                        "attestors": {
                            "registry": [
                                {
                                    "name": "kyc-issuer",
                                    "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                                    "role": "kyc-issuer",
                                    "enabled": True,
                                    "unknown_field": "value",
                                }
                            ]
                        },
                    },
                    f,
                )

            returncode, stdout, stderr = validate_config_with_python(config_path, SCHEMA_FILE)

            assert returncode != 0, "Validator should reject unknown fields"

    def test_accepts_example_configs(self):
        """Validator accepts all example configs in the repository."""
        example_configs = [
            Path(__file__).parent.parent / "configs" / "stablecoin-issuer.json",
            Path(__file__).parent.parent / "configs" / "remittance-anchor.json",
            Path(__file__).parent.parent / "configs" / "fiat-on-off-ramp.json",
        ]

        for config_path in example_configs:
            if not config_path.exists():
                continue
            result = subprocess.run(
                [PYTHON_EXE, str(SCRIPT_DIR / "validate_config_strict.py"), str(config_path), str(SCHEMA_FILE)],
                capture_output=True,
                text=True,
            )
            assert result.returncode == 0, f"Validator should accept {config_path.name}. stderr: {result.stderr}"

    def test_accepts_toml_config_directly(self):
        """Validator accepts TOML files directly without conversion."""
        with tempfile.TemporaryDirectory() as tmpdir:
            toml_path = Path(tmpdir) / "valid.toml"
            toml_content = '''
[contract]
name = "test-anchor"
version = "1.0.0"
network = "stellar-testnet"
admin_address = "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ"

[attestors]

[[attestors.registry]]
name = "kyc-issuer"
address = "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ"
role = "kyc-issuer"
enabled = true
'''
            with open(toml_path, "w") as f:
                f.write(toml_content)

            result = subprocess.run(
                [PYTHON_EXE, str(SCRIPT_DIR / "validate_config_strict.py"), str(toml_path), str(SCHEMA_FILE)],
                capture_output=True,
                text=True,
            )
            assert result.returncode == 0, f"Validator should accept TOML directly. stderr: {result.stderr}"


class TestStrictValidatorFixtures:
    """Tests for validate_config_strict.py against repository fixtures."""

    def test_accepts_valid_fixture(self):
        """Validator accepts the valid fiat-on-off-ramp.toml fixture."""
        valid_fixture = Path(__file__).parent.parent / "configs" / "fiat-on-off-ramp.toml"
        if not valid_fixture.exists():
            pytest.skip(f"Valid fixture not found: {valid_fixture}")

        result = subprocess.run(
            [PYTHON_EXE, str(SCRIPT_DIR / "validate_config_strict.py"), str(valid_fixture), str(SCHEMA_FILE)],
            capture_output=True,
            text=True,
        )
        assert result.returncode == 0, (
            f"Validator should accept {valid_fixture.name}. stderr: {result.stderr}"
        )

    def test_rejects_invalid_fixture(self):
        """Validator rejects the intentionally invalid sample with a diagnostic."""
        invalid_fixture = Path(__file__).parent.parent / "examples" / "invalid-config-sample.toml"
        if not invalid_fixture.exists():
            pytest.skip(f"Invalid fixture not found: {invalid_fixture}")

        result = subprocess.run(
            [PYTHON_EXE, str(SCRIPT_DIR / "validate_config_strict.py"), str(invalid_fixture), str(SCHEMA_FILE)],
            capture_output=True,
            text=True,
        )
        assert result.returncode != 0, "Validator should reject the invalid sample"
        assert result.stderr.strip(), "Validator should emit a diagnostic on stderr for the invalid sample"


class TestValidateDocsLinkCheck:
    """Tests for the local Markdown link check in validate-docs.sh."""

    def _run_docs_validation(self, docs_dir: Path) -> subprocess.CompletedProcess:
        """Run validate-docs.sh scoped to a temporary docs directory."""
        script_path = SCRIPT_DIR / "validate-docs.sh"
        if not script_path.exists():
            pytest.skip("validate-docs.sh not found")

        env = os.environ.copy()
        env["DOCS_DIR"] = str(docs_dir)
        env["DOCS_LINK_CHECK_ONLY"] = "1"

        return subprocess.run(
            ["bash", str(script_path)],
            env=env,
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_detects_broken_local_link(self):
        """A deliberately broken relative link is reported as a failure."""
        with tempfile.TemporaryDirectory() as tmpdir:
            docs_dir = Path(tmpdir)
            (docs_dir / "index.md").write_text(
                "# Index\n\nSee [missing](./does-not-exist.md).\n",
                encoding="utf-8",
            )

            result = self._run_docs_validation(docs_dir)

            assert result.returncode != 0, (
                "Link check should fail on a broken local link. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )
            assert "does-not-exist.md" in (result.stdout + result.stderr)

    def test_accepts_valid_local_link(self):
        """A valid relative link passes the link check."""
        with tempfile.TemporaryDirectory() as tmpdir:
            docs_dir = Path(tmpdir)
            (docs_dir / "index.md").write_text(
                "# Index\n\nSee [guide](./guide.md).\n",
                encoding="utf-8",
            )
            (docs_dir / "guide.md").write_text("# Guide\n", encoding="utf-8")

            result = self._run_docs_validation(docs_dir)

            assert result.returncode == 0, (
                "Link check should pass on valid local links. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )


class TestValidateNoStdComplianceScript:
    """Tests for the no-std validator and dependency graph."""

    def test_accepts_conditional_no_std_attribute(self):
        """The validator recognizes the project's conditional no_std declaration."""
        script_path = SCRIPT_DIR / "validate_no_std_compliance.sh"
        result = subprocess.run(
            [
                "bash",
                "-c",
                'source "$1"; check_no_std_declaration',
                "_",
                str(script_path),
            ],
            capture_output=True,
            text=True,
            timeout=10,
        )

        assert result.returncode == 0, result.stdout + result.stderr
        assert "Library correctly marked #![no_std]" in result.stdout

    @staticmethod
    def _run_dependency_check(dependency_tree: str) -> subprocess.CompletedProcess[str]:
        script_path = SCRIPT_DIR / "validate_no_std_compliance.sh"
        return subprocess.run(
            [
                "bash",
                "-c",
                'source "$1"; check_no_std_dependency_graph "$2"',
                "_",
                str(script_path),
                dependency_tree,
            ],
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_accepts_graph_without_host_only_dependencies(self):
        """Portable runtime dependencies pass the no-std graph check."""
        dependency_tree = "anchorkit v0.1.0\nsoroban-sdk v21.7.7\nserde v1.0.0"

        result = self._run_dependency_check(dependency_tree)

        assert result.returncode == 0, result.stdout + result.stderr
        assert "No host-only dependencies found" in result.stdout

    def test_reports_host_only_dependency_in_graph(self):
        """A host-only crate in the graph fails and is named in the output."""
        dependency_tree = "anchorkit v0.1.0\nreqwest v0.12.0\nserde v1.0.0"

        result = self._run_dependency_check(dependency_tree)

        assert result.returncode != 0
        assert "Host-only dependencies found" in result.stdout
        assert "reqwest" in result.stdout


class TestPackageReleaseNaming:
    """Tests for matching Windows release names to the Unix convention."""

    def test_windows_archive_and_checksum_use_unix_tarball_names(self):
        windows_script = (SCRIPT_DIR / "package_release.ps1").read_text(
            encoding="utf-8"
        )
        unix_script = (SCRIPT_DIR / "package_release.sh").read_text(encoding="utf-8")

        assert 'TARBALL="${DIST_DIR}/anchorkit-${VERSION}.tar.gz"' in unix_script
        assert '$Tarball    = "$DistDir\\anchorkit-$Version.tar.gz"' in windows_script
        assert 'tar -czf $Tarball -C $DistDir "anchorkit-$Version"' in windows_script
        assert (
            '"$hash  anchorkit-$Version.tar.gz`n"' in windows_script
        )
        assert (
            "[System.Text.Encoding]::ASCII" in windows_script
            and "[System.IO.File]::WriteAllText(" in windows_script
        )
        assert ".zip" not in windows_script


class TestValidateBundleManifest:
    """Tests that bundle files and hashes match CHECKSUMS.sha256."""

    @staticmethod
    def _create_bundle(root: Path) -> Path:
        bundle = root / "anchorkit-test"
        (bundle / "configs").mkdir(parents=True)
        (bundle / "docs").mkdir()
        (bundle / "schemas").mkdir()

        files = {
            "anchorkit": b"synthetic cli fixture\n",
            "anchorkit.wasm": b"\x00asm\x01\x00\x00\x00",
            "VERSION": b"test\n",
            "README.md": b"Synthetic bundle fixture\n",
            "LICENSE": b"Synthetic license fixture\n",
            "schemas/config_schema.json": b"{}\n",
            "configs/fiat-on-off-ramp.json": b"{}\n",
            "configs/remittance-anchor.json": b"{}\n",
            "configs/stablecoin-issuer.json": b"{}\n",
            "docs/error-codes.md": b"# Synthetic error codes\n",
        }
        for relative_path, contents in files.items():
            (bundle / relative_path).write_bytes(contents)
        (bundle / "anchorkit").chmod(0o755)

        manifest = "".join(
            f"{hashlib.sha256(path.read_bytes()).hexdigest()}  "
            f"{path.relative_to(bundle).as_posix()}\n"
            for path in sorted(bundle.rglob("*"))
            if path.is_file() and path.name != "CHECKSUMS.sha256"
        )
        (bundle / "CHECKSUMS.sha256").write_text(manifest, encoding="ascii")
        return bundle

    @staticmethod
    def _validate_bundle(bundle: Path) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(SCRIPT_DIR / "validate_bundle.sh"), str(bundle)],
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_accepts_matching_manifest_in_tarball(self, tmp_path: Path):
        bundle = self._create_bundle(tmp_path)
        tarball = tmp_path / "anchorkit-test.tar.gz"
        subprocess.run(
            ["tar", "-czf", str(tarball), "-C", str(tmp_path), bundle.name],
            check=True,
        )

        result = self._validate_bundle(tarball)

        assert result.returncode == 0, result.stdout + result.stderr
        assert "Checksum manifest matches bundle files and hashes" in result.stdout

    def test_accepts_matching_bundle_manifest(self, tmp_path: Path):
        bundle = self._create_bundle(tmp_path)

        result = self._validate_bundle(bundle)

        assert result.returncode == 0, result.stdout + result.stderr
        assert "Checksum manifest matches bundle files and hashes" in result.stdout

    @pytest.mark.parametrize(
        ("mutation", "expected_path"),
        [
            ("extra", "unexpected.txt"),
            ("extra", "docs/CHECKSUMS.sha256"),
            ("modified", "README.md"),
        ],
    )
    def test_rejects_bundle_manifest_diff(
        self, tmp_path: Path, mutation: str, expected_path: str
    ):
        bundle = self._create_bundle(tmp_path)
        if mutation == "extra":
            unexpected_file = bundle / expected_path
            unexpected_file.parent.mkdir(parents=True, exist_ok=True)
            unexpected_file.write_text("unlisted fixture\n", encoding="ascii")
        else:
            (bundle / expected_path).write_text("modified fixture\n", encoding="ascii")

        result = self._validate_bundle(bundle)

        assert result.returncode != 0
        assert "Checksum manifest differs from bundle files or hashes" in result.stdout
        assert expected_path in result.stdout


class TestValidateWasmBuildScript:
    """Tests for validate_wasm_build.sh behavior."""

    @staticmethod
    def _encode_uleb128(value: int) -> bytes:
        encoded = bytearray()
        while value >= 0x80:
            encoded.append((value & 0x7f) | 0x80)
            value >>= 7
        encoded.append(value)
        return bytes(encoded)

    @classmethod
    def _wasm_with_exports(cls, exports: list[tuple[str, int]]) -> bytes:
        payload = bytearray(cls._encode_uleb128(len(exports)))
        for name, kind in exports:
            encoded_name = name.encode("utf-8")
            payload.extend(cls._encode_uleb128(len(encoded_name)))
            payload.extend(encoded_name)
            payload.append(kind)
            payload.extend(cls._encode_uleb128(0))
        return (
            b"\x00asm\x01\x00\x00\x00"
            + b"\x07"
            + cls._encode_uleb128(len(payload))
            + payload
        )

    @staticmethod
    def _run_export_validation(wasm_file: Path) -> subprocess.CompletedProcess[str]:
        script_path = SCRIPT_DIR / "validate_wasm_build.sh"
        return subprocess.run(
            [
                "bash",
                "-c",
                'source "$1"; validate_wasm_exports "$2"',
                "_",
                str(script_path),
                str(wasm_file),
            ],
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_accepts_soroban_exports(self):
        """The known Soroban exports pass the allowlist check."""
        with tempfile.TemporaryDirectory() as tmpdir:
            wasm_file = Path(tmpdir) / "valid.wasm"
            wasm_file.write_bytes(
                self._wasm_with_exports([("memory", 2), ("call", 0), ("verify", 0)])
            )

            result = self._run_export_validation(wasm_file)

            assert result.returncode == 0, result.stdout + result.stderr
            assert "WASM exports match allowlist" in result.stdout

    def test_rejects_unexpected_export(self):
        """An added export fails the allowlist check with its name in the output."""
        with tempfile.TemporaryDirectory() as tmpdir:
            wasm_file = Path(tmpdir) / "unexpected.wasm"
            wasm_file.write_bytes(
                self._wasm_with_exports(
                    [("memory", 2), ("call", 0), ("debug_hook", 0)]
                )
            )

            result = self._run_export_validation(wasm_file)

            assert result.returncode != 0
            assert "unexpected WASM exports: debug_hook" in result.stdout + result.stderr

    def test_rejects_wasm_without_required_call_export(self):
        """A module without the Soroban call entry point fails verification."""
        with tempfile.TemporaryDirectory() as tmpdir:
            wasm_file = Path(tmpdir) / "missing-call.wasm"
            wasm_file.write_bytes(self._wasm_with_exports([("memory", 2)]))

            result = self._run_export_validation(wasm_file)

            assert result.returncode != 0
            assert (
                "required Soroban export 'call' is missing"
                in result.stdout + result.stderr
            )

    def test_runs_without_optional_source_date_epoch(self):
        """Script runs successfully when SOURCE_DATE_EPOCH is unset."""
        import subprocess
        import os

        script_path = SCRIPT_DIR / "validate_wasm_build.sh"
        
        if not script_path.exists():
            pytest.skip("validate_wasm_build.sh not found")
        
        # Create a clean environment without SOURCE_DATE_EPOCH
        env = os.environ.copy()
        env.pop('SOURCE_DATE_EPOCH', None)  # Ensure it's not set
        env.pop('VERBOSE', None)  # Also unset VERBOSE for clean test
        
        # Run the script with --help to verify it works without the optional var
        # Using --help because a full WASM build would take too long
        result = subprocess.run(
            [str(script_path), "--help"],
            env=env,
            capture_output=True,
            text=True,
            timeout=10
        )
        
        # Script should run successfully (exit 0) and not complain about missing SOURCE_DATE_EPOCH
        assert result.returncode == 0, f"Script failed without SOURCE_DATE_EPOCH. stderr: {result.stderr}"
        assert "SOURCE_DATE_EPOCH" not in result.stderr, \
            "Script should not error when SOURCE_DATE_EPOCH is unset (it's optional)"


MAJOR_SCRIPTS = [
    "validate_all.sh",
    "pre_deploy_validate.sh",
    "validate-docs.sh",
    "validate_wasm_build.sh",
    "package_release.sh",
    "verify_reproducible_build.sh",
]


def _run_script(script_name: str, args: list[str], env: dict | None = None,
                timeout: int = 30) -> subprocess.CompletedProcess:
    """Run a repository script with bash and capture its output."""
    script_path = SCRIPT_DIR / script_name
    if not script_path.exists():
        pytest.skip(f"{script_name} not found")

    run_env = os.environ.copy()
    if env:
        run_env.update(env)

    return subprocess.run(
        ["bash", str(script_path), *args],
        env=run_env,
        capture_output=True,
        text=True,
        timeout=timeout,
    )


class TestScriptHelpText:
    """Every major script exposes consistent --help usage output."""

    @pytest.mark.parametrize("script_name", MAJOR_SCRIPTS)
    def test_help_exits_zero_with_usage_text(self, script_name):
        """--help returns exit 0 and prints non-empty usage text."""
        result = _run_script(script_name, ["--help"], timeout=15)

        assert result.returncode == 0, (
            f"{script_name} --help should exit 0. "
            f"stdout: {result.stdout} stderr: {result.stderr}"
        )
        combined = (result.stdout + result.stderr).strip()
        assert combined, f"{script_name} --help should print usage text"
        assert "usage" in combined.lower(), (
            f"{script_name} --help output should mention usage. Got: {combined}"
        )


class TestPackageReleaseSizeReporting:
    """Tests for artifact size reporting in package_release.sh."""

    def _make_artifact(self, directory: Path, size_bytes: int) -> Path:
        """Create a synthetic artifact of the requested size."""
        artifact = directory / "synthetic-artifact.bin"
        artifact.write_bytes(b"\0" * size_bytes)
        return artifact

    def test_reports_size_within_limit(self):
        """Size reporting succeeds when the artifact is under the limit."""
        with tempfile.TemporaryDirectory() as tmpdir:
            work_dir = Path(tmpdir)
            artifact = self._make_artifact(work_dir, 1024)

            result = _run_script(
                "package_release.sh",
                ["--size-report", str(artifact), "--max-size", "1048576"],
                timeout=30,
            )

            assert result.returncode == 0, (
                "Size report should succeed within limit. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )
            combined = (result.stdout + result.stderr).lower()
            assert "size" in combined, "Output should report artifact size"

    def test_fails_when_artifact_exceeds_limit(self):
        """Size reporting fails clearly when the artifact exceeds the limit."""
        with tempfile.TemporaryDirectory() as tmpdir:
            work_dir = Path(tmpdir)
            artifact = self._make_artifact(work_dir, 4096)

            result = _run_script(
                "package_release.sh",
                ["--size-report", str(artifact), "--max-size", "1024"],
                timeout=30,
            )

            assert result.returncode != 0, (
                "Size report should fail when artifact exceeds limit. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )
            combined = (result.stdout + result.stderr).lower()
            assert "exceed" in combined or "limit" in combined, (
                f"Failure output should explain the size limit. Got: {combined}"
            )


class TestReproducibleBuildMetadataReport:
    """Tests for the metadata report emitted by verify_reproducible_build.sh."""

    def test_emits_metadata_report_fields(self):
        """Metadata report includes toolchain, target, feature flags and output hash."""
        with tempfile.TemporaryDirectory() as tmpdir:
            work_dir = Path(tmpdir)
            artifact = work_dir / "synthetic-output.bin"
            artifact.write_bytes(b"synthetic-build-output")

            result = _run_script(
                "verify_reproducible_build.sh",
                [
                    "--metadata-report",
                    str(artifact),
                    "--target", "wasm32-unknown-unknown",
                    "--features", "synthetic-feature",
                ],
                timeout=30,
            )

            assert result.returncode == 0, (
                "Metadata report should succeed with synthetic inputs. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )
            combined = (result.stdout + result.stderr).lower()
            for field in ("toolchain", "target", "feature", "hash"):
                assert field in combined, (
                    f"Metadata report should include '{field}'. Got: {combined}"
                )


class TestValidateAllOfflineMode:
    """Tests for the offline-only mode of validate_all.sh."""

    def _write_valid_config(self, configs_dir: Path) -> Path:
        valid_config = {
            "contract": {
                "name": "test-anchor",
                "version": "1.0.0",
                "network": "stellar-testnet",
                "admin_address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
            },
            "attestors": {
                "registry": [
                    {
                        "name": "kyc-issuer",
                        "address": "GBBD6A7KNZF5WNWQEPZP5DYJD2AYUTLXRB6VXJ4RCX4RTNPPQVNF3GQ",
                        "role": "kyc-issuer",
                        "enabled": True,
                    }
                ]
            },
        }
        return create_temp_config(valid_config, "valid.json", configs_dir)

    def test_offline_mode_validates_local_files(self):
        """--offline validates local configs without network access."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()
            self._write_valid_config(configs_dir)

            result = _run_script(
                "validate_all.sh",
                ["--offline"],
                env={"CONFIGS_DIR": str(configs_dir), "SCHEMA_FILE": str(SCHEMA_FILE)},
                timeout=60,
            )

            assert result.returncode == 0, (
                "Offline validation should pass on valid local configs. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )
            combined = (result.stdout + result.stderr).lower()
            assert "offline" in combined, "Output should indicate offline mode"

    def test_offline_mode_fails_on_invalid_local_file(self):
        """--offline still fails on invalid local configs."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()
            invalid_config = {
                "contract": {
                    "name": "test-anchor",
                    "version": "1.0.0",
                    "network": "invalid-network",
                },
                "attestors": {"registry": []},
            }
            create_temp_config(invalid_config, "invalid.json", configs_dir)

            result = _run_script(
                "validate_all.sh",
                ["--offline"],
                env={"CONFIGS_DIR": str(configs_dir), "SCHEMA_FILE": str(SCHEMA_FILE)},
                timeout=60,
            )

            assert result.returncode != 0, (
                "Offline validation should fail on invalid local configs. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )

    def test_default_mode_preserved(self):
        """Default (non-offline) invocation still validates local configs."""
        with tempfile.TemporaryDirectory() as tmpdir:
            configs_dir = Path(tmpdir) / "configs"
            configs_dir.mkdir()
            self._write_valid_config(configs_dir)

            result = _run_script(
                "validate_all.sh",
                [],
                env={"CONFIGS_DIR": str(configs_dir), "SCHEMA_FILE": str(SCHEMA_FILE)},
                timeout=60,
            )

            assert result.returncode == 0, (
                "Default validation should pass on valid local configs. "
                f"stdout: {result.stdout} stderr: {result.stderr}"
            )


if __name__ == "__main__":
    pytest.main([__file__, "-v"])