# ReelFrame

ReelFrame is a native Mac app for recording part of one display with a live camera cutout and microphone. It writes a single MP4 on your Mac. It has no account, upload service, or third-party runtime dependencies.

## Make a Reel

1. Open **ReelFrame.app**. The **9:16** preset produces a 1080 × 1920 movie. Arrange the app or website you want to demonstrate in a tall, narrow window. A larger selection gives you more source pixels.
2. Choose your camera and microphone. **Remove background** uses Apple Vision on your Mac. **Mirror** flips both the preview and the recorded presenter. Turn it off if you need printed text on camera to be readable.
3. Click **Select area**. On first use, macOS requests Screen & System Audio Recording access and the enabled input permissions. If asked to quit and reopen, do that, then select the area again. You can review access in System Settings → Privacy & Security.
4. Drag diagonally across the display. The outline follows the selected ratio. Release to preview, or press **Esc** while drawing to cancel. Camera and microphone preview begin only after a selection.
5. Center yourself in the camera, then drag the camera box to move it. Drag a white corner or use the slider to resize. Check the mic meter as you speak. **Lock camera** lets clicks go through. Drag the control panel by its header to move it. The panel and guides stay out of the movie.
6. Click **Record**. The camera locks automatically. Wait for **Live** and the red frame after the three-second countdown. Use **Move & resize** during the take to reposition yourself, then **Lock camera** to resume clicking through.
7. Click **Stop** on the panel or the stop icon in the menu bar. **Show last take** reveals the MP4 in Finder. **Reuse area** repeats the framing for that format.

The default save folder is `~/Movies/ReelFrame`. Click the folder name to change it. Files use H.264 video at a target of 30 fps and AAC mono audio when the mic is on. The app records only your selected microphone, excluding internal system audio. You can turn either input off. The camera is composited into the saved video, so set its position and size before or during the take.

## Framing and privacy

- **9:16** exports 1080 × 1920, **4:5** exports 1080 × 1350, **1:1** exports 1080 × 1080 and **16:9** exports 1920 × 1080. **Free** keeps the dragged aspect ratio at the display's backing resolution up to 1920 pixels along the longer side, rounded to even dimensions.
- The selection stays fixed on one display. Switching between apps changes what is recorded within the frame. Notifications, pop-ups, and other windows that enter it may appear. Consider enabling Focus. Protected video may appear black.
- The presenter uses a square center crop. Even lighting and a clear silhouette help the mask. The camera and mic stay active during preview, but no movie is written until Record. The × button exits preview.
- If you plug in an input with the app already open, use **Refresh devices** in the appropriate menu. If permissions change after a rebuild, check the entries for the current copy of ReelFrame in System Settings and reopen the app.

## Build and checks

macOS 15 or later with Apple Command Line Tools or Xcode. The build script targets the current Mac's architecture and signs the local bundle ad hoc. Quit ReelFrame before rebuilding.

```sh
./build.sh
./test.sh
bash Tests/windows.sh
```

The media checks encode synthetic frames and PCM samples, then decode and verify the results. The window checks render only the app's own views offscreen and simulate dragging a selection. To also test Vision, pass the 512 × 512 [scikit-image astronaut fixture](https://scikit-image.org/docs/stable/api/skimage.data.html#skimage.data.astronaut) as the first argument to `Tests/windows.sh`. None of these checks opens a webcam, listens to a microphone, or captures the desktop. Tests and build caches live under `.build`.

For a live check, select a known screen landmark at each edge, say a short phrase with a visible clap, move the camera while a page is still, then scroll and stop. Play back the MP4 to check the crop, speech timing, mask edges, pointer, and absence of controls.

## License

ReelFrame is licensed under the [MIT License](LICENSE).
