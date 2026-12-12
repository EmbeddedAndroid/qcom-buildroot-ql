#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
"""Unit tests of flash-lava-test.py: python3 -m unittest discover qcom/lava

PyYAML, where installed, parses the jobs back; without it the YAML checks
are skipped and the job structure is checked before emitting.
"""
import importlib.util
import os
import re
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("flt", os.path.join(HERE, "flash-lava-test.py"))
flt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(flt)

try:
    import yaml
except ImportError:
    yaml = None

class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def plan(self, text):
        path = os.path.join(self.tmp.name, "plan")
        with open(path, "w") as f:
            f.write(text)
        return path

    def run_gen(self, plan, *extra):
        out = os.path.join(self.tmp.name, "job.yaml")
        args = ["--device-type", "dt", "--job-name", "jn", "--plan", plan,
                "--test-repo", "https://example.org/td.git", "--test-branch", "b",
                "--rawprogram", "rawprogram0.xml rawprogram1.xml", "--patch", "patch0.xml",
                "--storage", "emmc", "-o", out] + list(extra)
        flt.main(args)
        with open(out) as f:
            text = f.read()
        return text, (yaml.safe_load(text) if yaml else None)

    def initramfs(self, plan, *extra):
        return self.run_gen(plan, "--flash-name", "b-flash.qcomflash.tar.gz",
                            "--uki-cmdline", "console=ttyMSM0,115200 earlycon",
                            "--uki-dtb", "b-el2.dtb", *extra)


class PlanTest(Base):
    def test_parse(self):
        p = self.plan("# comment\n"
                      "a  path/a.yaml\n"
                      "b path/b.yaml X=1 Y=\"two words\"  # trailing\n")
        self.assertEqual(flt.parse_plan(p), [("a", "path/a.yaml", {}, None),
                                             ("b", "path/b.yaml", {"X": "1", "Y": "two words"}, None)])

    def test_repo(self):
        p = self.plan("repo tk https://example.org/tk.git main\n"
                      "a path/a.yaml\n"
                      "b tk:Runner/b.yaml X=1\n")
        self.assertEqual(flt.parse_plan(p), [("a", "path/a.yaml", {}, None),
                                             ("b", "Runner/b.yaml", {"X": "1"},
                                              ("https://example.org/tk.git", "main"))])

    def test_errors(self):
        for text in ["a\n", "a p.yaml NOEQUALS\n", "a p.yaml 'open\n", "# empty\n",
                     "repo tk https://example.org/tk.git\na p.yaml\n",
                     "a tk:p.yaml\nrepo tk https://example.org/tk.git main\n",
                     "repo t:k https://example.org/tk.git main\na p.yaml\n",
                     "repo tk https://example.org/tk.git main\n"
                     "repo tk https://example.org/tk.git dev\na tk:p.yaml\n"]:
            with self.subTest(text=text):
                with self.assertRaises(SystemExit):
                    flt.parse_plan(self.plan(text))


@unittest.skipUnless(yaml, "PyYAML not installed")
class JobTest(Base):
    def test_initramfs(self):
        _, j = self.initramfs(self.plan("t automated/t.yaml K=v\n"), "--ramdump")
        self.assertEqual(j["visibility"], "public")
        acts = [list(a)[0] for a in j["actions"]]
        self.assertEqual(acts, ["deploy", "deploy", "boot", "boot", "test"])
        dl = j["actions"][0]["deploy"]
        self.assertEqual(dl["to"], "downloads")
        self.assertEqual(dl["images"]["flash"]["headers"]["Authorization"], "<FLASH_TOKEN>")
        self.assertEqual(dl["images"]["ingredients"]["url"], "<INGREDIENTS_URL>")
        steps = dl["postprocess"]["docker"]["steps"]
        self.assertIn("--cmdline='console=ttyMSM0,115200 earlycon'", " ".join(steps))
        self.assertIn("--devicetree=ingredients/b-el2.dtb", " ".join(steps))
        self.assertEqual(j["actions"][1]["deploy"]["qcomflash"]["url"],
                         "downloads://b-flash-ukified.qcomflash.tar.gz")
        qdl = j["actions"][2]["boot"]
        self.assertTrue(qdl["ramdump"])
        self.assertEqual(qdl["rawprogram"], "rawprogram0.xml rawprogram1.xml")
        login = j["actions"][3]["boot"]
        self.assertNotIn("reset", login)
        self.assertNotIn("login_commands", login["auto_login"])
        self.assertEqual(login["prompts"], ["\\n# "])
        d = j["actions"][4]["test"]["definitions"][0]
        self.assertEqual(d, {"name": "t", "from": "git", "repository": "https://example.org/td.git",
                             "branch": "b", "path": "automated/t.yaml", "history": False,
                             "parameters": {"K": "v"}})

    def test_repo_definitions(self):
        sha = "0123456789abcdef0123456789abcdef01234567"
        _, j = self.initramfs(self.plan("repo tk https://example.org/tk.git %s\n"
                                        "repo br https://example.org/br.git dev\n"
                                        "a a.yaml\nb tk:b.yaml\nc br:c.yaml\n" % sha))
        d = j["actions"][4]["test"]["definitions"]
        self.assertEqual(d[0], {"name": "a", "from": "git", "repository": "https://example.org/td.git",
                                "branch": "b", "path": "a.yaml", "history": False})
        self.assertEqual(d[1], {"name": "b", "from": "git", "repository": "https://example.org/tk.git",
                                "revision": sha, "path": "b.yaml", "history": False})
        self.assertEqual(d[2], {"name": "c", "from": "git", "repository": "https://example.org/br.git",
                                "branch": "dev", "path": "c.yaml", "history": False})

    def test_no_history(self):
        # The clones go into the initramfs; their .git would only add size.
        text, _ = self.initramfs(self.plan("repo tk https://example.org/tk.git main\n"
                                           "a a.yaml\nb tk:b.yaml\n"))
        self.assertEqual(len(re.findall(r"^ +history: false$", text, re.M)), 2)

    def test_postprocess_image(self):
        _, j = self.initramfs(self.plan("t t.yaml\n"))
        self.assertEqual(j["actions"][0]["deploy"]["postprocess"]["docker"]["image"],
                         flt.POSTPROCESS_IMAGE)
        self.assertNotIn("@", flt.POSTPROCESS_IMAGE)
        _, j = self.initramfs(self.plan("t t.yaml\n"), "--postprocess-image", "x/y:1")
        self.assertEqual(j["actions"][0]["deploy"]["postprocess"]["docker"]["image"], "x/y:1")

    def test_bootaa64_fallback(self):
        _, j = self.initramfs(self.plan("t t.yaml\n"))
        steps = " ".join(j["actions"][0]["deploy"]["postprocess"]["docker"]["steps"])
        self.assertIn("if [ -f ingredients/bootaa64.efi ]; then mcopy -i efi.bin "
                      "ingredients/bootaa64.efi ::/EFI/BOOT/bootaa64.efi; "
                      "mcopy -i efi.bin uki.efi ::/EFI/Linux/uki.efi; "
                      "else mcopy -i efi.bin uki.efi ::/EFI/BOOT/bootaa64.efi; fi", steps)
        self.assertNotIn("mcopy -i efi.bin uki.efi ::/EFI/Linux/uki.efi",
                         j["actions"][0]["deploy"]["postprocess"]["docker"]["steps"])

    def test_yaml_quoting(self):
        text, j = self.initramfs(self.plan("t t.yaml A=yes B=010 C='a: b' D=\"x # y\" "
                                           "E=@x F=%x G=login:\n"))
        self.assertEqual(j["actions"][4]["test"]["definitions"][0]["parameters"],
                         {"A": "yes", "B": "010", "C": "a: b", "D": "x # y",
                          "E": "@x", "F": "%x", "G": "login:"})


class OptionTest(Base):
    def test_initramfs_options(self):
        with self.assertRaises(SystemExit):
            self.run_gen(self.plan("t t.yaml\n"))

    @unittest.skipUnless(yaml, "PyYAML not installed")
    def test_efi_sector_size(self):
        for extra, size in [((), 4096), (("--efi-sector-size", "512"), 512)]:
            with self.subTest(size=size):
                _, j = self.initramfs(self.plan("t t.yaml\n"), *extra)
                steps = j["actions"][0]["deploy"]["postprocess"]["docker"]["steps"]
                self.assertIn("mkfs.fat -F 32 -S %d efi.bin" % size, steps)
        with self.assertRaises(SystemExit):
            self.initramfs(self.plan("t t.yaml\n"), "--efi-sector-size", "4k")


if __name__ == "__main__":
    unittest.main()
