# WoPlay Mupen64Plus for Switch

Run from the repository root in a devkitPro environment with the Switch Mesa libraries installed. Set `MESA_SDK_DIR` to the portlibs prefix with NVC0, Zink and NVK. On MSYS set `WOPLAY_PYTHON` to the Windows Python executable when the MSYS Python package is unavailable.

```sh
git submodule update --init --recursive
bash gbastation/build-switch.sh
python3 woplay-sdk/tools/cores/native/package.py . switch build/wo-switch/tico-mupen64plus.nro build/wo-switch/mupen64plus.zip --settings build/wo-switch/settings.json
```

Install the whole module in WoPlay/modules. The NRO needs the launcher session, settings and UI assets. Keep the NRO name in module.json. The active session supplies all profile, save, screenshot, cheat and return paths.

WoPlay uses paraLLEl-RDP on Vulkan (NVK) exclusively. The pause menu draws directly into the game's Vulkan render pass. The settings schema omits the renderer picker and GLideN64 options. Old renderer preferences are ignored.

Cartridge and controller pak files are replaced within their own directory. Up to three prior versions are kept in backups/. If the game was interrupted between renames, the next launch restores the adjacent .previous file when the main save is missing.

Use ZL + ZR to open the menu. The first five slots are manual. Automatic saving on exit is optional and uses only slot six. Existing game files keep their names. The previous state stays beside the slot as .previous so that replacement uses same-directory renames. Legacy .srm data supplies missing save components. Existing .state0 through .state5 files in the session search directory remain readable until a new save occupies that slot.

For a Switch regression run, verify all four pads and controller paks, shader selection on Vulkan, slot previews across consecutive launches and both return targets (WoPlay and HOME). Eden does not reproduce the HBL handoff.
