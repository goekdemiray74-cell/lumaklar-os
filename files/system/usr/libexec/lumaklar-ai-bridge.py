#!/usr/bin/env python3
# LumaKlar OS - AT-SPI2 Agent Bridge (v0.1, proof of concept)
#
# Reads the accessible UI tree of the currently FOCUSED application window
# via AT-SPI2 (the same accessibility API screen readers use) and prints it
# as JSON: role, name, state, on-screen position. An agent can then act on
# real UI elements by their id instead of parsing screenshots and guessing
# pixel coordinates.
#
# Element "id" is the AT-SPI child-index path from the window root, e.g.
# "0.2.1". It is re-resolved fresh from a freshly-fetched active window on
# every call - nothing is cached between invocations, so acting on a stale
# id from an old UI state fails loudly instead of clicking the wrong thing.
#
# Each invocation is a new short-lived process (started by the
# usr/bin/lumaklar-ai-bridge wrapper, which also handles the PUR-mode
# check, the on-screen notification and the audit log). There is no
# background daemon.
#
# Only ever targets the window the user is currently looking at (AT-SPI
# "ACTIVE" state) - it will not silently act on a background window.

import sys
import os
import json


def _fail(msg, code=1):
    print(msg, file=sys.stderr)
    sys.exit(code)


def _load_atspi():
    try:
        import gi
        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi
        return Atspi
    except Exception as exc:
        _fail(
            "AT-SPI2 nicht verfuegbar (keine grafische Sitzung, Accessibility "
            f"deaktiviert, oder Pakete fehlen): {exc}"
        )


def _active_frame(Atspi):
    try:
        desktop = Atspi.get_desktop(0)
    except Exception:
        return None, None
    if desktop is None:
        return None, None
    try:
        app_count = desktop.get_child_count()
    except Exception:
        return None, None
    for i in range(app_count):
        try:
            app = desktop.get_child_at_index(i)
        except Exception:
            continue
        if app is None:
            continue
        try:
            app_name = app.get_name() or "?"
        except Exception:
            app_name = "?"
        try:
            frame_count = app.get_child_count()
        except Exception:
            continue
        for j in range(frame_count):
            try:
                frame = app.get_child_at_index(j)
                if frame is not None and frame.get_state_set().contains(Atspi.StateType.ACTIVE):
                    return app_name, frame
            except Exception:
                continue
    return None, None


def _node_entry(node, Atspi, path):
    role, name = "?", ""
    enabled = focused = visible = False
    bounds = None
    try:
        role = node.get_role_name()
        name = node.get_name() or ""
        state = node.get_state_set()
        enabled = state.contains(Atspi.StateType.ENABLED)
        focused = state.contains(Atspi.StateType.FOCUSED)
        visible = state.contains(Atspi.StateType.VISIBLE)
    except Exception:
        pass
    try:
        component = node.get_component_iface()
        if component:
            ext = component.get_extents(Atspi.CoordType.SCREEN)
            bounds = {"x": ext.x, "y": ext.y, "w": ext.width, "h": ext.height}
    except Exception:
        pass
    entry = {
        "id": ".".join(str(p) for p in path) or "root",
        "role": role,
        "name": name,
        "enabled": enabled,
        "focused": focused,
        "visible": visible,
    }
    if bounds:
        entry["bounds"] = bounds
    return entry


def _walk(node, Atspi, path, out, max_depth, depth=0):
    if node is None or depth > max_depth:
        return
    out.append(_node_entry(node, Atspi, path))
    try:
        count = node.get_child_count()
    except Exception:
        return
    for i in range(count):
        try:
            child = node.get_child_at_index(i)
        except Exception:
            continue
        _walk(child, Atspi, path + [i], out, max_depth, depth + 1)


def _resolve(frame, dotted_id):
    if dotted_id in ("root", ""):
        return frame
    node = frame
    for part in dotted_id.split("."):
        try:
            idx = int(part)
            node = node.get_child_at_index(idx) if node is not None else None
        except Exception:
            node = None
        if node is None:
            _fail(f"Element-ID '{dotted_id}' existiert nicht mehr im aktuellen Fenster. Erst 'dump' erneut ausfuehren.")
    return node


def cmd_dump(args):
    Atspi = _load_atspi()
    app_name, frame = _active_frame(Atspi)
    if frame is None:
        _fail("Keine aktive, barrierefreie Anwendung gefunden (keine grafische Sitzung oder AT-SPI nicht aktiv).")
    nodes = []
    _walk(frame, Atspi, [], nodes, max_depth=12)
    print(json.dumps({"app": app_name, "elements": nodes}, ensure_ascii=False, indent=2))


def cmd_click(args):
    if not args:
        _fail("Usage: lumaklar-ai-bridge click <element-id>")
    Atspi = _load_atspi()
    app_name, frame = _active_frame(Atspi)
    if frame is None:
        _fail("Keine aktive, barrierefreie Anwendung gefunden. Erst 'dump' ausfuehren.")
    node = _resolve(frame, args[0])
    try:
        action = node.get_action_iface()
    except Exception:
        action = None
    if not action or action.get_n_actions() < 1:
        _fail("Element unterstuetzt keine Aktion (kein klickbarer Button/Link).")
    action.do_action(0)
    print(f"OK: Aktion ausgefuehrt auf '{args[0]}' in {app_name}")


def cmd_type(args):
    if not args:
        _fail("Usage: lumaklar-ai-bridge type <element-id> <text>")
    Atspi = _load_atspi()
    app_name, frame = _active_frame(Atspi)
    if frame is None:
        _fail("Keine aktive, barrierefreie Anwendung gefunden. Erst 'dump' ausfuehren.")
    node = _resolve(frame, args[0])
    text = args[1] if len(args) > 1 else ""
    try:
        editable = node.get_editable_text_iface()
    except Exception:
        editable = None
    if not editable:
        _fail("Element ist kein Textfeld (EditableText wird nicht unterstuetzt).")
    editable.set_text_contents(text)
    print(f"OK: Text gesetzt auf '{args[0]}' in {app_name}")


def cmd_status(args):
    Atspi = _load_atspi()
    app_name, frame = _active_frame(Atspi)
    if frame is None:
        print("Keine aktive, barrierefreie Anwendung gefunden (keine grafische Sitzung oder AT-SPI nicht aktiv).")
        return
    print(f"AT-SPI-Bus OK. Aktives Fenster: {app_name}")


COMMANDS = {"dump": cmd_dump, "click": cmd_click, "type": cmd_type, "status": cmd_status}


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        _fail(f"Usage: {sys.argv[0]} <dump|click|type|status> [args...]")
    COMMANDS[sys.argv[1]](sys.argv[2:])


if __name__ == "__main__":
    main()
