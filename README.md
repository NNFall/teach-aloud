# Teach Aloud

**English Classroom Simulator**

Teach a robotics lesson in English. Walk around a first-person classroom, show Leo and Max a part, ask one of them to move an object, or explain a slide in your own words. Typed and spoken conversations use a dedicated Teach Aloud server.

![A first-person view of the Teach Aloud robotics classroom](docs/images/classroom.png)

[Windows builds](https://github.com/NNFall/teach-aloud/releases) · [Подробная инструкция на русском](docs/ru.md) · [View from the entrance](docs/images/entrance.png) · [Meet a pupil](docs/images/pupil.png)

## Start on Windows

If you have the Windows build, run `build/TeachAloud.exe` from the extracted project folder. You can explore the classroom, handle objects and show slides before connecting a server. Python on the Windows client is needed only for optional PDF and PPTX conversion.

For a source checkout, use the Windows x64 edition of Godot 4.8. In the Project Manager, import `game/project.godot` and press **F5** to run the project. For PowerShell, replace `godot` with the path to your executable if needed.

```powershell
git clone https://github.com/NNFall/teach-aloud.git TeachAloud
Set-Location TeachAloud
& godot --headless --path game --import
& godot --path game
```

To make the Windows executable, install the matching Godot 4.8 export templates and pass your console executable to the build script. If it is on your path as `godot`, use the command below. The output goes to `build/TeachAloud.exe`. [Build script](tools/build.ps1)

```powershell
.\tools\build.ps1 -GodotConsoleExe (Get-Command godot -CommandType Application).Source
```

Use **WASD** and the mouse to move and look, **E** to interact, and **Tab** to choose Leo or Max. Once connected, hold **Space** or the on-screen talk button to speak; press **Enter** if you prefer typing. Pupils speak without showing their reply text by default. **J** globally replays the last fully heard reply from either pupil in its original voice, without sending another request or repeating its action. **K** shows or hides that reply's text. Turn on automatic subtitles in settings if you want every new spoken reply displayed. If speech is unavailable, the reply appears as text automatically. **C** releases or recaptures the cursor for mouse controls; release it to hold the on-screen talk button with the mouse. Press **Q** to give the selected pupil the floor, **H** for a hint, and **Esc** for settings and audio devices. [Full controls and setup in Russian](docs/ru.md)

## Present and review

- Press **P** to show the included three-slide robotics lesson and use **← / →** or **Page Up / Page Down** to change pages. Both classroom displays follow the same slide. On a new slide, press **Q** to invite the selected pupil to ask a question about it.
- Press **I** to select one or more personal slides. PNG, JPEG and WebP open directly. PDF and PPTX use a local converter. Imported decks are kept in the application's local data. [Presentation setup](tools/PRESENTATION.md)
- Open **История разговора** from the pause menu for a recap of this lesson. Independent attempts, attempts after a hint and unrecognised voice turns have separate counts. You can optionally load a D24 CSV and review vocabulary matches from this lesson. The dictionary stays in the running application's memory.

## Connect to a game server

Deploy the Teach Aloud backend on your VPS and give the Windows client its HTTPS URL and session token. Set `TEACH_ALOUD_SERVER_URL` and `TEACH_ALOUD_SESSION_TOKEN` in the environment that starts the game, or put `url` and `token` in `user://connection.json` in the game's per-user data folder. [Server setup](ai/README.md)

The backend uses official OpenAI Realtime for spoken turns and synthetic replies, and the OpenAI Responses API for typed turns and slide analysis. When you send a turn, the game can include recent dialogue and the relevant classroom state. It sends the current slide image only on request, such as when you ask for a question about a new slide. Keep the OpenAI API key on the server. Keep server addresses, session tokens and private lesson material out of public commits.

## Prototype scope

The room supports a fixed set of interactive objects and pupil actions. Pupils can ask for clarification when an instruction leaves a choice open, and the game checks actions against the scene. The presentation importer preserves slide proportions and renders static pages. Speech recognition and generated dialogue can make mistakes. Pupil replies require a working connection to the deployed service.

## Checks

After importing the project assets, run the navigation, gesture and lesson checks from the repository root. Gesture and lesson checks use `--no-service` to exercise a deterministic keyboard-driven test scenario without contacting the game server or changing your lesson history. The voice test uses a mock server and deliberately checks rejection of an invalid certificate.

```powershell
& godot --headless --path game --fixed-fps 60 --script ../tests/navigation.gd
& godot --headless --path game --fixed-fps 60 --script ../tests/gestures.gd -- --no-service
& godot --headless --path game --fixed-fps 60 --script ../tests/lesson.gd -- --no-service
& godot --headless --audio-driver Dummy --path game --script ../tests/voice.gd
```

[What the navigation suite covers](tests/NAVIGATION.md)

[Voice client checks](tests/VOICE.md) · [Editable Blender models and exporters](models/original/README.md) · [Godot license](third_party/godot/LICENSE.txt) · [Third-party notices](third_party/godot/COPYRIGHT.txt)
