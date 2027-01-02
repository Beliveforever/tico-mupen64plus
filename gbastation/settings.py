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
system, display, parallel, _ = tabs
tabs.remove(parallel)
screen, fast, hud = display["sections"]
system["sections"].insert(1, fast)
resolution, vi, accuracy = parallel["sections"]
scale, down, readback, dither, crop = resolution["options"]
scale.update(label="渲染分辨率", description="按 640×240 示意。游戏中按当前画面列出尺寸，并显示实际输出。")
for item in scale["choices"]:
    factor = int(item["value"].rstrip("x"))
    item["label"] = f"{640 * factor}×{240 * factor}"
crop["menu_stepper"] = True
mode, size = screen["options"]
size.update(label="画面尺寸", menu_variants={
    "key":"display_mode",
    "choices":{"Display":["Stretch","4:3","16:9","Original"], "Integer":["1x","2x","Auto"]},
    "fallback":{"Display":"Original", "Integer":"Auto"},
})
hud["options"][1]["label"] = "分辨率显示位置"
hud["options"][0]["label"] = "帧率显示位置"
advanced = "show_advanced_video"
display["sections"] = [
    screen, {"title":"画质", "options":[scale, dict(
        key="n64_gpu_profile", label="掌机 GPU 频率", type="enum", default="system",
        description="仅在游戏中申请，暂停或退出恢复。最高档选择系统支持的 921 MHz 以内频率，耗电和发热会增加。",
        choices=[dict(value="system", label="系统"), dict(value="460", label="460.8 MHz"),
                 dict(value="768", label="768 MHz"), dict(value="max", label="最高")])]}, hud,
    {"title":"高级", "options":[dict(key=advanced,label="高级画面选项",type="enum",default="off",
        choices=[dict(value="off",label="收起"),dict(value="on",label="展开")])]},
    {"title":"采样与裁切","options":[down,readback,dither,crop]}, vi, accuracy,
]
for section in display["sections"][4:]:
    for option in section["options"]:
        option.update(visible_if=advanced,visible_value="on")

for tab in tabs:
    for section in tab["sections"]:
        for option in section["options"]:
            for choice in option.get("choices", []):
                if "label" in choice:
                    choice["label"] = {
                        "Integer":"整数缩放", "Display":"比例缩放", "Stretch":"拉伸", "Original":"原始",
                        "Auto":"自动", "Hold":"按住", "Toggle":"切换", "Unlimited":"不限速",
                        "Fullspeed":"全速", "memory":"记忆卡", "rumble":"振动包", "none":"无", "transfer":"转接卡",
                        "Don't Ignore":"不忽略","Ignore TLB Exceptions if not using TLB":"未使用时忽略",
                        "Always Ignore TLB Exceptions":"始终忽略", "Hidden":"隐藏","Top left":"左上",
                        "Top right":"右上","Bottom left":"左下","Bottom right":"右下",
                        "Bob":"逐场插值","Weave":"交织合帧","1x":"1 倍","2x":"2 倍","4x":"4 倍","8x":"8 倍",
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
            # Queue RDP work across frames. Keep explicit per-game sync overrides.
            if option["key"] == "mupen64plus-parallel-rdp-synchronous":
                option["default"] = "False"
            if option["key"] == "mupen64plus-CountPerOp":
                option.update(visible_if="mupen64plus-Framerate",visible_value="Original")
            if option["key"] in {"mupen64plus-FrameDuping", "mupen64plus-IgnoreTLBExceptions",
                                 "mupen64plus-parallel-rsp-hle-audio", "mupen64plus-virefresh"}:
                option.pop("restart", None)
            if option["key"] in {"mupen64plus-CountPerOpDenomPot", "mupen64plus-CountPerOp",
                                 "mupen64plus-astick-sensitivity","mupen64plus-astick-deadzone"}:
                option["menu_stepper"] = True
            for item in option.get("choices", []):
                item["label"] = {"True":"开启","False":"关闭","disable":"关闭","standard":"标准",
                                 "3point":"三点过滤"}.get(item["label"],item["label"])
tabs.append({"name":"着色器", "pausePage":"display", "displayTab":"着色器", "sections":[
    {"title":"内置着色器", "options":[
        dict(key="shader_preset",label="画面效果",type="string",default="",menu_choices=[
            dict(value="",label="关闭"),dict(value="romfs:/shaders/xbrz.slangp",label="xBRZ"),
            dict(value="romfs:/shaders/eagle.slangp",label="Eagle"),
            dict(value="romfs:/shaders/crt-easymode.slangp",label="CRT 柔和")]),
        dict(key="shader_parameters",label="着色器参数",type="string",default="{}",editor_only=True),
    ]},
]})
path.write_text(json.dumps(settings, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
