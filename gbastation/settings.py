"""Build the WoPlay schema from the options for this renderer build."""
import json
import sys
from copy import deepcopy
from pathlib import Path

path = Path(sys.argv[1])
settings = json.loads(path.read_text(encoding="utf-8"))
tabs = settings["tabs"]
controls = tabs[-1]["sections"]
mapping = controls.pop()
mapping["title"] = "P1"
for option in mapping["options"]:
    option["type"] = "binding"
    option.pop("choices", None)
    option.pop("choice_set", None)
for player in range(1, 5):
    section = deepcopy(mapping)
    section["title"] = f"P{player}"
    if player > 1:
        for option in section["options"]:
            option["key"] = f'p{player}_' + option["key"]
    controls.append(section)

hotkeys = [
    ("menu_hotkey", "打开菜单", "ZL+ZR"),
    ("quick_save_hotkey", "快速保存 · 槽位 1", "StickR+A"),
    ("quick_load_hotkey", "快速读取 · 槽位 1", "StickR+B"),
    ("screenshot_hotkey", "截图", "StickR+X"),
]
for section in tabs[1]["sections"]:
    for option in section["options"][:]:
        if option["key"] == "fast_forward_hotkey":
            hotkeys.append((option["key"], option["label"], option["default"]))
            section["options"].remove(option)
controls.insert(0, {"title": "功能按键", "options": [
    dict(key=key, label=label, type="binding", default=value)
    for key, label, value in hotkeys
]})
tabs[0]["sections"].append({"title": "即时存档", "options": [
    dict(key="auto_save_on_exit", label="退出时自动保存", type="bool", default="disabled", bool_true_value="enabled", bool_false_value="disabled")
]})
path.write_text(json.dumps(settings, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
