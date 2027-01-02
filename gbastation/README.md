# WoPlay Mupen64Plus for Switch

Run from the repository root in a devkitPro environment with the Switch Mesa libraries installed. Set `MESA_SDK_DIR` to the portlibs prefix with NVC0, Zink and NVK. On MSYS set `WOPLAY_PYTHON` to the Windows Python executable when the MSYS Python package is unavailable.

```sh
git submodule update --init --recursive
bash gbastation/build-switch.sh
python3 woplay-sdk/tools/cores/native/package.py . switch build/wo-switch/tico-mupen64plus.nro build/wo-switch/mupen64plus.zip --settings build/wo-switch/settings.json
```

Install the whole module in WoPlay/modules. The NRO needs the launcher session, settings and UI assets. Keep the NRO name in module.json. The active session supplies all profile, save, screenshot, cheat and return paths.

WoPlay uses paraLLEl-RDP on Vulkan (NVK) exclusively. The pause menu draws directly into the game's Vulkan render pass. The settings schema omits the renderer picker and GLideN64 options. Old renderer preferences are ignored.

The Switch menu uses the matching SDK menu sources in `woplay-sdk`. The generator in `gbastation/settings.py` keeps the original option keys. The picture tab separates aspect or integer presentation from internal RDP scaling. Advanced options can be collapsed without resetting them. The shader tab offers quick choices for built-ins while the stored shader path remains a string so custom presets still load. Fast-forward speed and mode live in the emulation settings.

The pause menu derives pixel labels from the last valid VI image and its effective scale. It reports the post-crop, post-downsample output separately. The launcher uses a 640×240 example until a live VI is available. Stored scale keys remain compatible. At native settings the VI supplies an opaque view directly to the Vulkan compositor. Shader presets still use the conversion and history path.

The optional handheld GPU setting defaults to system policy. It requests a device-advertised frequency up to the selected limit (921 MHz maximum), subject to firmware and clock-manager policy. With sys-clk IPC v4 it requests a temporary GPU override only when none exists. The core releases the request on pause, loss of focus and normal exit. It never updates the title profile. Forced termination can skip cleanup, so check the system overlay after a crash. When testing, record the sustained rate from the log and compare the same scene at the same settings.

Runtime changes are read from the active WoPlay profile. The emulation thread applies the latest settings at a frame boundary. VI timing, TLB handling, RSP audio, repeat presentation and the regular VI filters can change during play. Changing internal render scale, supersampled readback or its dithering requires rebuilding the RDP command processor. CPU instruction timing and expansion memory are initialized when the ROM opens.

The generated Switch schema defaults to asynchronous RDP submission. Existing explicit synchronous RDP settings take precedence. If a game reads back a framebuffer too early, enable synchronous RDP for that game and retest the same scene. The stock unrotated path samples the uploaded XRGB image during composition. Custom presets still run the shader chain. Check both 4:3 and 16:9 after closing the pause menu, and verify a new state preview at each size.

The Switch audio producer resamples the game's stereo PCM to 48 kHz and submits 20 ms blocks to libnx audout. A slot stays owned by the service until its descriptor is released. Pause and fast forward stop new submissions. On exit the emulation thread must be joined before closing audout. Check the final queued, released, nonSilent and drops counters alongside the renderer shutdown and clean exit messages. A small number of blocks may still be queued when playback stops.

For timing comparisons, divide the number of new frame handoffs by the elapsed time in each video log sample. Repeated presentations and genuine low frame rate game animations can make the host's FPS readout misleading. Test a moving scene as well as menus. Log startup and shader compilation stalls separately from sustained gameplay.

The Switch RDP logs counts of accelerated row clears, color-only prepasses and texture-only batches every 240 frame contexts at debug level. The clear path requires 2x supersampled readback, imported RDRAM and an aligned, uniform RGBA5551 fill. Other fills keep the normal rasterizer. For diagnostic builds only, setting PARALLEL_RDP_BENCH to 2 before RDP initialization reports retired GPU timing intervals every 120 contexts. Nested intervals overlap. Disable timing for FPS comparisons.

The uniform VI scaler shares the original integer interpolation and gamma lookup. Per-line transforms, interlace, gamma dithering and the VI fetch workaround use the general scaler. Regenerate vi_uniform.inc with the glslc command in vi_uniform.frag after shader edits. Validate the binary with spirv-val targeting Vulkan 1.1 and check a progressive scene, black transitions, cropping, pause and return on hardware.

Cartridge and controller pak files are replaced within their own directory. Up to three prior versions are kept in backups/. If the game was interrupted between renames, the next launch restores the adjacent .previous file when the main save is missing.

Use ZL + ZR to open the menu. The first five slots are manual. Automatic saving on exit is optional and uses only slot six. Existing game files keep their names. The previous state stays beside the slot as .previous so that replacement uses same-directory renames. Legacy .srm data supplies missing save components. Existing .state0 through .state5 files in the session search directory remain readable until a new save occupies that slot.

For a Switch regression run, verify all four pads and controller paks, shader selection on Vulkan, slot previews across consecutive launches and both return targets (WoPlay and HOME). Eden does not reproduce the HBL handoff.
