#!/usr/bin/python3 -I
"""The panel is built the first time it's opened, not at shell startup.

OledPanel.qml is most of the plugin's memory, and the bar builds a widget per
monitor, so OledBarWidget.qml keeps the panel's Loader inactive until
something opens it. These checks keep it that way, keep every way in (a
click, the panel IPC target, the shell's summon and toggle) opening it on the
first try, and keep the panel free of anything that has to run while it's
closed: the OLED, its IPC and its settings live in Service.qml.

    python3 -I tests/test_panel.py
"""

import pathlib
import re
import sys
import unittest

sys.dont_write_bytecode = True

ROOT = pathlib.Path(__file__).resolve().parents[1]
BAR = (ROOT / "OledBarWidget.qml").read_text()
PANEL = (ROOT / "OledPanel.qml").read_text()
SERVICE = (ROOT / "Service.qml").read_text()


def body(text, start):
    """The text between the brace at or after `start` and its match."""
    i = text.index("{", start) + 1
    begin, depth = i, 1
    while depth:
        depth += {"{": 1, "}": -1}.get(text[i], 0)
        i += 1
    return text[begin:i - 1]


def blocks(text, type_name):
    for match in re.finditer(r"(?<![\w.])" + type_name + r"\s*\{", text):
        yield text.count("\n", 0, match.start()) + 1, body(text, match.start())


def function(text, name):
    match = re.search(r"\bfunction " + name + r"\(", text)
    if not match:
        raise AssertionError(f"no function {name}()")
    return body(text, match.end())


def panel_loader():
    found = [b for _, b in blocks(BAR, "Loader") if re.search(r"\bid:\s*panelLoader\b", b)]
    assert len(found) == 1, found
    return found[0]


def on_loaded():
    loader = panel_loader()
    return body(loader, loader.index("onLoaded:"))


class LazyPanel(unittest.TestCase):
    def test_the_panel_loader_starts_inactive(self):
        loader = panel_loader()
        self.assertIn("OledPanel.qml", loader)
        self.assertRegex(loader, re.compile(r"^\s*active:\s*false\s*$", re.M))
        self.assertEqual(len(re.findall(r"\bactive:", loader)), 1)
        self.assertNotIn("asynchronous", loader)

    def test_open_and_toggle_build_the_panel_when_it_is_missing(self):
        for name in ("open", "toggle"):
            self.assertIn("requestPanel(", function(BAR, name), name)
        request = function(BAR, "requestPanel")
        self.assertIn("pendingOpen = wanted", request)
        self.assertRegex(request, r"if \(wanted\) panelLoader\.active = true")
        self.assertIn("pendingOpen = false", function(BAR, "close"))

    def test_a_pending_open_is_carried_out_once_loaded(self):
        loaded = on_loaded()
        inject = loaded.index("root.injectPanel()")
        consume = loaded.index("root.pendingOpen = false")
        opens = loaded.index("panel.open()")
        # Wired to the bar first: the panel won't open without its anchor.
        self.assertLess(inject, consume)
        self.assertLess(consume, opens)

    def test_nothing_reaches_into_a_panel_that_may_not_exist(self):
        unguarded = [
            line.strip()
            for line in BAR.splitlines()
            for name in ("panelItem", "panelLoader.item")
            if name + "." in line and line.index(name) == line.index(name + ".")
        ]
        self.assertEqual(unguarded, [])

    def test_the_bar_still_sees_open_and_close_before_the_panel_exists(self):
        # Bar.findPanelWidget skips a widget whose `opened` is undefined.
        self.assertRegex(BAR, r"readonly property bool opened: panelItem \?[^\n]*: false")
        self.assertRegex(BAR, r"readonly property bool popoutSwitchClosing: panelItem \?[^\n]*: false")

    def test_ipc_lives_outside_the_panel(self):
        self.assertRegex(PANEL, re.compile(r"^\s*manageIpc:\s*false\s*$", re.M))
        for needle in ("IpcHandler", "ShellIpc", "GlobalShortcut", "Process", "FileView"):
            self.assertNotIn(needle, PANEL, needle)
        self.assertIn('target: "io.github.auxxed.steelseries-oled.panel"', BAR)
        self.assertIn('target: "io.github.auxxed.steelseries-oled"', SERVICE)

    def test_the_panel_only_animates_while_open(self):
        # Kept after its first open, it still costs nothing while closed.
        loops = []
        for type_name in ("Timer", "FrameAnimation", r"\w*Animation on \w+"):
            for line, b in blocks(PANEL, type_name):
                own = re.sub(r"\{[^{}]*\}", "", b)
                if type_name == "FrameAnimation" or "repeat: true" in own or "Animation.Infinite" in own:
                    loops.append((line, re.search(r"running:\s*([^\n]*)", own)))
        self.assertTrue(loops)
        self.assertEqual([n for n, run in loops if not run or "opened" not in run.group(1)], [])
        gifs = list(blocks(PANEL, "AnimatedImage"))
        self.assertTrue(gifs)
        for line, b in gifs:
            self.assertRegex(b, r"paused:\s*!root\.opened", f"OledPanel.qml:{line}")


if __name__ == "__main__":
    unittest.main()
