# AspectLoom • iOS

Record one take for two screens. ONE CAM saves vertical and landscape versions to Photos, with a floating preview for the second composition. Built in Swift with AVFoundation and Core Image.

## Build

Open `TwinFrame.xcodeproj` in Xcode with the iOS 17 SDK or newer. Select your signing team, replace the example bundle identifier and run on a physical iPhone. Allow Camera, Microphone and Photos access. Available lenses and simultaneous capture depend on the device.

### Shooting guide for iPhone 16 Pro Max

Hold the phone upright. The large frame is the vertical 9:16 image. The floating monitor shows the 16:9 output. Drag it to move it, or hide it in settings. Both files still save to Photos.

## First take

1. Leave PRO off and select ONE for the smoothest zoom. Tap 0.5, 1, 2 or 5, or pinch the main preview. You can do this during video capture. The number at the right is live zoom.
2. Swipe down on the main picture to browse looks. Pick Dazz Cam, ProCCD or the original collection, then swipe down to advance within that collection. Swipe up with the strip open to go back. The three-circle button opens the strip without advancing. Thumbnails use a sample of the current scene. The large preview stays live.
3. Tap a thumbnail, adjust Mix and tap the checkmark. Original removes the look. The shutter also closes the strip and captures with your selection.
4. Tap PHOTO or VIDEO. The shutter takes a paired photo or starts and stops a recording. Wait for “Saved both to Photos” before leaving the app. Start with a short Full HD 30 fps clip and check both files.
5. Tap ONE and choose Front for a selfie landscape file alongside the vertical rear view. Use the flip button to exchange perspectives. A physical lens change may reset an unsupported pairing to ONE.

## App icon

Sunset is the default. Open the sliders menu and choose App icon to switch to Aurora, Prism or Silver.

## Looks

Dazz Cam and ProCCD each have eight inspired looks. These are ONE CAM interpretations of film and compact camera styles. Try C 400 in daylight or U300 Sea for cooler tones.

The 15 original treatments cover warm daylight, cool tungsten, saturated slide, faded instant, green film, grainy noir, sepia, cyan compact, pink compact, party flash colour, icy sharpening, low-resolution grain, glow, cinematic dusk and high-contrast monochrome. The Party 07 look changes colour and falloff. Turn on the actual flash separately if needed.

The sliders menu includes a date stamp and **Import .cube LUT**. Use a compatible RGB 3D LUT from Files, with 2–65 points per axis, a 0–1 input domain and a file size up to 18 MB. Use an SDR LUT appropriate for an sRGB input. A LUT replaces the current preset. Imported data stays in memory for this session. The date stamp and the selected look are baked into both files. Keep Original selected and Date stamp off for clean output.

## PRO

PRO keeps continuous rear zoom by default. For extra manual controls, choose Physical lens · full manual in the sliders menu. Pinch zoom then stays on the selected camera. Tap a parameter to reveal its slider. Yellow identifies a selection or a manual setting. A dash means the active camera does not expose the control.

| Control | What it changes |
| --- | --- |
| EV | Bias for automatic exposure. Moving it returns ISO and speed to auto. |
| ISO and SPEED | Adjusting one holds the other near its current value. AUTO on either releases both. |
| FOCUS | Lens position. AUTO restores autofocus. |
| WB and TINT | Colour temperature and green–magenta bias. AUTO releases the pair. |

The PRO histogram samples the main feed before grading. The measured frame rate is the delivered camera rate, not a guarantee of encoded frame rate. The audio bar shows input level with the microphone enabled. Use the sliders menu for zebra highlights, green edge peaking or a two-colour luminance view. These are preview aids, not calibrated broadcast scopes. They do not appear in the files. Changing capture configuration resets manual settings.

## Limits and checks

- The iPhone selects the physical lens in Auto. Low light, focus distance and active format can change the switchover point. In DUAL or full manual, changing physical lenses reconfigures capture and can briefly interrupt the image. During recording, a switch requires a compatible format, frame rate and camera pairing. 2× is a main-camera crop.
- Single-camera stills use the selected format’s photo output. Dual stills use two video frames within 50 ms, with a 1920-pixel source width cap. Dual video uses independent timestamps and can drop frames under load.
- Video saves two SDR MOV files using HEVC or H.264 with optional mono AAC sound. HD, Full HD and 4K are source limits. A 2160 × 3840 feed can yield a 2144 × 1206 landscape file. Check the size readout. Test demanding combinations for heat and dropped frames.
- The current release does not implement Apple Log, ProRes, RAW, HDR mastering, Live Photos, Night mode stacking, sensor depth effects, Cinematic mode, spatial video, external-drive recording, cloud collaboration or remote multicamera control.

## Design and engineering sources

[Apple Camera Control](https://support.apple.com/guide/iphone/use-the-camera-control-iph0c397b154/ios) informed the separation of shooting, zoom and look selection. ONE CAM uses [AVFoundation zoom ramping](https://developer.apple.com/documentation/avfoundation/avcapturedevice/ramp%28tovideozoomfactor%3Awithrate%3A%29), [display zoom scaling](https://developer.apple.com/documentation/avfoundation/avcapturedevice/displayvideozoomfactormultiplier) and [virtual camera switchover](https://developer.apple.com/documentation/avfoundation/avcapturedevice/virtualdeviceswitchovervideozoomfactors) to keep one rear session running in Auto and standard PRO.

The [Dazz Cam listing](https://apps.apple.com/us/app/dazz-cam-vintage-camera/id1422471180) informed the film families. [ProCCD](https://apps.apple.com/ro/app/proccd-digital-film-camera/id1616113199) informed the compact colour, date imprint and adjustable strength. All included recipes are original. Neither app’s internal assets or filter libraries are bundled.

[Blackmagic Camera’s specifications](https://www.blackmagicdesign.com/products/blackmagiccamera/techspecs) informed manual controls and the separation between preview aids and recorded colour. The scope above describes the implemented subset.
