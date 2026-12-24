"""Build the WoPlay schema from the options for this renderer build."""
import json
import sys
from copy import deepcopy
from pathlib import Path

path = Path(sys.argv[1])
settings = json.loads(path.read_text(encoding="utf-8"))
tabs = settings["tabs"]
tabs[:] = [tab for tab in tabs if not tab["name"].endswith("_video")]
for section in tabs[0]["sections"]:
    section["options"] = [o for o in section["options"] if o["key"] != "tico_renderer"]
tabs[0]["sections"] = [s for s in tabs[0]["sections"] if s["options"]]
controls = tabs[-1]["sections"]
mapping = controls.pop()
mapping["title"] = "P1"
for option in mapping["options"]:
    option["type"] = "binding"
    option["binding_target"] = option["key"]
    option.pop("choices", None)
    option.pop("choice_set", None)
    option.pop("choices_ref", None)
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
for tab in tabs:
    name = tab["name"].rsplit("_", 1)[-1]
    if name == "parallel":
        tab["displayTab"] = "paraLLEl-RDP"
    for section in tab["sections"]:
        for option in section["options"]:
            for choice in option.get("choices", []):
                if "label" in choice:
                    choice["label"] = {
                        "Integer":"整数缩放", "Display":"比例缩放", "Stretch":"拉伸", "Original":"原始",
                        "Auto":"自动", "Hold":"按住", "Toggle":"切换", "Unlimited":"不限速",
                        "Fullspeed":"全速", "Memory":"记忆卡", "Rumble":"振动包", "None":"无",
                    }.get(choice["label"], choice["label"])
overlay = {"title":"遮罩", "options":[
    dict(key="overlayEnabled", label="启用遮罩", type="bool", default=False,
         bool_true_value=True, bool_false_value=False, overlay_control=True),
    dict(key="overlayPath", label="遮罩路径", type="string", default="", overlay_control=True),
    dict(key="overlayLayer", label="遮罩层级", type="enum", default="above", overlay_control=True,
         choices=[dict(value="above",label="游戏上层"), dict(value="below",label="游戏下层")]),
]}
tabs.append({"name":"遮罩", "pausePage":"display", "displayTab":"遮罩", "sections":[overlay]})

for tab in tabs:
    for section in tab["sections"]:
        for option in section["options"]:
            for item in option.get("choices", []):
                item["label"] = {"True":"开启","False":"关闭","disable":"关闭","standard":"标准",
                                 "3point":"三点过滤"}.get(item["label"],item["label"])
tabs[1]["sections"].append({"title":"着色器", "options":[
    dict(key="shader_preset",label="着色器预设",type="string",default="",editor_only=True),
    dict(key="shader_parameters",label="着色器参数",type="string",default="{}",editor_only=True),
]})
path.write_text(json.dumps(settings, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
