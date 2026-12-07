#!/usr/bin/env python3
# Run under Xvfb with the WebKitGTK bindings and xdotool.
import json
import os
from pathlib import Path
import subprocess
import sys

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
gi.require_version("WebKit2", "4.1")
from gi.repository import Gdk, GLib, Gtk, WebKit2

SOURCE = "(" + Path(__file__).with_name("reading-bar-tap-targets.js").read_text() + ")"
TARGETS = SOURCE + "()"
TAP_WIDTHS = (320, 360, 390)
OPEN_MENU = SOURCE + "('menu')"
WIDTH_MENU = SOURCE + "('width')"


def until(condition, timeout=10):
    loop = GLib.MainLoop()
    deadline = GLib.get_monotonic_time() + timeout * 1_000_000

    def check():
        if condition() or GLib.get_monotonic_time() >= deadline:
            loop.quit()
            return GLib.SOURCE_REMOVE
        return GLib.SOURCE_CONTINUE

    GLib.timeout_add(10, check)
    loop.run()
    return condition()


def evaluate(view, expression):
    result = []

    def finished(widget, response):
        try:
            result.append(widget.evaluate_javascript_finish(response).to_string())
        except GLib.Error as error:
            result.append(error)

    view.evaluate_javascript("JSON.stringify(" + expression + ")", -1, None, None, None, finished)
    if not until(lambda: bool(result)):
        raise TimeoutError(expression)
    if isinstance(result[0], Exception):
        raise result[0]
    return json.loads(result[0])


def open_page(view, url):
    view.load_uri(url)
    assert until(lambda: view.get_uri() == url and not view.is_loading()), url


def probe(view, window, url, size, width):
    window.resize(width, 900)
    assert until(lambda: view.get_allocated_width() == width), width
    open_page(view, url)
    measured = evaluate(view, TARGETS)
    assert measured["font"] == f"{size}px", measured
    assert measured["viewport"] == width, measured
    issues = measured["issues"]
    actions = measured["actions"]
    # The text width control appears only on windows wider than 40em.
    width_shown = any(action["name"] == "Text width" for action in actions)
    if width_shown != (width > 40 * size):
        issues.append(f"Text width shown: {width_shown} at {width}px")
    wrapped = None
    if width_shown:
        layout = evaluate(view, WIDTH_MENU)
        issues.extend(layout["issues"])
        wrapped = layout["wrapped"]
    if width in TAP_WIDTHS:
        section = "/xhtml_section_chunks/" in url
        assert len(actions) == (4 if section else 2), actions
        window_surface = view.get_window()
        if width == 320 and size == 32 and os.environ.get("READING_BAR_SCREENSHOTS"):
            edition = "section" if section else "single"
            output = Path(os.environ["READING_BAR_SCREENSHOTS"]) / f"webkit-{edition}-320-200.png"
            Gdk.pixbuf_get_from_window(window_surface, 0, 0, width, 900).savev(str(output), "png", [], [])

        _, left, top = window_surface.get_origin()
        for action in actions:
            name = action["name"]
            # Send a primary pointer activation at the glyph from outside the page.
            x, y = left + action["x"], top + action["y"]
            subprocess.run(["xdotool", "mousemove", str(x), str(y), "click", "1"], check=True)
            if action["target"] is not None:
                until(lambda: evaluate(view, OPEN_MENU) is not None, timeout=1)
                opened = evaluate(view, OPEN_MENU)
                if opened is None or opened["id"] != action["target"]:
                    issues.append(f"Tapping {name} opened {opened}")
                elif opened["clipped"]:
                    issues.append(f"{name} panel is outside the visible viewport")
            elif not until(lambda: view.get_uri() == action["href"], timeout=1.5):
                opened = evaluate(view, OPEN_MENU)
                issues.append(f"Tapping {name} left the URL at {view.get_uri()} with {opened} open")
            if view.get_uri() != url:
                open_page(view, url)
            else:
                evaluate(view, "(document.querySelector('.reading-popover:popover-open')?.hidePopover(), null)")
    print(json.dumps({
        "engine": "webkitgtk", "font": measured["font"], "viewport": width, "url": url,
        "controls": len(actions), "wrapped": wrapped, "issues": issues,
    }), flush=True)
    return issues


def main():
    assert len(sys.argv) == 3, "Pass a section page with both neighbors and the single page"
    urls = [Path(path).resolve().as_uri() for path in sys.argv[1:]]
    window = Gtk.Window()
    window.set_decorated(False)
    view = WebKit2.WebView()
    window.add(view)
    window.move(0, 0)
    window.show_all()
    settings = view.get_settings()
    settings.set_hardware_acceleration_policy(WebKit2.HardwareAccelerationPolicy.NEVER)

    issues = []
    for size in (16, 24, 32):
        settings.set_default_font_size(size)
        assert settings.get_default_font_size() == size
        for width in (*TAP_WIDTHS, 32 * size - 1, 32 * size + 1, 40 * size - 1, 40 * size + 1, 1280):
            for url in urls:
                issues.extend(probe(view, window, url, size, width))
    window.destroy()
    assert not issues, issues


if __name__ == "__main__":
    main()
