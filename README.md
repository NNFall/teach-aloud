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

## Start with one word

Press **M** for the lesson map or launch the game with `-- --lessons`. Pick the first node with **Enter**. You can greet the class with one word. Hold **Space** while speaking, or use **Enter** to type. After the pupil finishes, **N** starts the next exercise. **M** returns to the map.

![First three lessons completed and a word due for review](docs/images/course-map.png)

The 12 short lessons progress from naming objects to short requests, two-turn conversations and three-turn teaching tasks. Four lessons check the classroom itself. A pupil must finish opening a window, closing a door or delivering the right box. Showing the cube requires the teacher to handle it. **V** reveals a keyword, **H** requests help, and **B** reviews your attempts. **L** leaves the course for the free practice scenes.

Load a D24 CSV in **Esc → История занятия**. The map can use 40 classroom terms in three situations each. A new task gives a Russian cue before you see any English. The game checks words, common forms, selected context clues and question patterns. It can miss valid alternatives. Successful recalls gradually space out practice. A hint brings the word back sooner. Local progress keeps your best result for each completed lesson.

## Teach a two-turn lesson

1. Press **L** once for a short introduction, **Tab** to pick Leo or Max and **V** for up to two optional vocabulary targets. Hold **Space** while talking, or use **Enter** to type. Wait for the pupil to reply.
2. Say the second line in your own words. **H** opens a private hint on request. **B** reviews your attempts and **V** lets you try the same short scene again. The word counter checks for use, without judging mastery.
3. **Q** invites the selected pupil to ask a question. Moving the cursor does not switch pupils. **J** replays the last completed recording without a new request or action. **K** reveals or hides the pupil's text. Subtitles are off by default. If speech fails the reply is shown as text.
4. Use **WASD** and the mouse to move. A green **E** and corner marks show what you can pick up. Press **E** to interact, select a nearby pupil with empty hands, or give them an object you're carrying. Left-click to point. **C** frees or recaptures the cursor.

The personal feedback card is enabled by default. It shows your latest short phrase with simple hesitations removed. Red marks words to change. Green marks additions and replacements. This text-only check runs separately from spoken replies and can be disabled under **Esc → Настройки → Разбор моих фраз**. It does not evaluate pronunciation. Speech recognition and suggested edits can be wrong.

Leo uses Echo and Max uses Ballad. Set a speed from **0.25×** to **1.5×**. The default is **1.0×**. A new speed takes effect with the next synthesized reply. Replays always use the speed of the original recording.

## Present and review

- Press **P** to show the included three-slide robotics lesson and use **← / →** or **Page Up / Page Down** to change pages. Both classroom displays follow the same slide. On a new slide, press **Q** to invite the selected pupil to ask a question about it.
- The **Первый урок** guide is open by default and presents seven steps in Russian. Press **G** to collapse or expand it; `[` and `]` move back or forward through the steps. **L** cycles through the main lesson and three mini-lessons, restarting the selected lesson. **V** optionally selects up to two topic words from D24, or built-in lesson words when there are no matches. A phrase using a revealed word counts as assisted in that scene. **B** requests a text review of the current lesson and sends only the task, selected words, brief scene details and up to 12 recent text turns. After the guide, continue with an open-ended lesson. [Full controls and setup in Russian](docs/ru.md)
- Press **I** to select one or more personal slides. PNG, JPEG and WebP open directly. PDF and PPTX use a local converter. Imported decks are kept in the application's local data. [Presentation setup](tools/PRESENTATION.md)
- Open **История занятия** from the pause menu for a recap of this lesson. Independent attempts, attempts after a hint and unrecognised voice turns have separate counts. You can optionally load a D24 CSV for local matching with scene vocabulary. The full CSV is not sent to the server; at most two selected task words can be included in a practice request.

## Connect to a game server

Deploy the Teach Aloud backend on your VPS and give the Windows client its HTTPS URL and session token. Set `TEACH_ALOUD_SERVER_URL` and `TEACH_ALOUD_SESSION_TOKEN` in the environment that starts the game, or put `url` and `token` in `user://connection.json` in the game's per-user data folder. [Server setup](ai/README.md)

When live voice is available, the game keeps an authenticated WebSocket to the classroom server while active. It sends microphone audio only during push-to-talk, in 80 ms chunks. Release commits the turn, so pauses do not trigger a response. Each turn allows 30 seconds of audio. Older servers can still accept the completed recording over HTTPS.

The backend uses official OpenAI Realtime for spoken turns and synthesized replies, with audio streaming enabled, and the OpenAI Responses API for typed turns, private coaching and slide analysis. When you send a turn, the game can include recent dialogue and the relevant classroom state. It sends the current slide image only on request, such as when you ask for a question about a new slide. Keep the OpenAI API key on the server. Keep server addresses, session tokens and private lesson material out of public commits.

## Prototype scope

The room supports a fixed set of interactive objects and pupil actions. Pupils can ask for clarification when an instruction leaves a choice open, and the game checks actions against the scene. The presentation importer preserves slide proportions and renders static pages. Speech recognition and generated dialogue can make mistakes. If a phrase is still unrecognised after one automatic recheck of the recording, try saying it again more briefly or type it with **Enter**; recognition is not guaranteed. Pupil replies require a working connection to the deployed service.

## Checks

After importing the project assets, run the navigation, gesture and lesson checks from the repository root. Gesture and lesson checks use `--no-service` to exercise a deterministic keyboard-driven test scenario without contacting the game server or changing your lesson history. The voice test uses a mock server and deliberately checks rejection of an invalid certificate.

```powershell
& godot --headless --path game --fixed-fps 60 --script ../tests/navigation.gd
& godot --headless --path game --fixed-fps 60 --script ../tests/gestures.gd -- --no-service
& godot --headless --path game --fixed-fps 60 --script ../tests/lesson.gd -- --no-service
& godot --headless --path game --fixed-fps 60 --script ../tests/gait.gd
foreach ($test in 'course_context', 'course_lexicon', 'course_progress', 'course_map_ui') {
    & godot --headless --audio-driver Dummy --path game --script "../tests/$test.gd"
}
& godot --headless --audio-driver Dummy --path game --fixed-fps 60 --script ../tests/course_play.gd -- --no-service
foreach ($test in 'guide', 'highlight', 'listening', 'line_card', 'line_feedback') {
    & godot --headless --audio-driver Dummy --path game --script "../tests/$test.gd" -- --no-service
}
foreach ($test in 'voice', 'stream', 'coach') {
    & godot --headless --audio-driver Dummy --path game --script "../tests/$test.gd"
}
python -B -m unittest discover -s qa/ai
```

[What the navigation suite covers](tests/NAVIGATION.md)

[Voice client checks](tests/VOICE.md) · [Editable Blender models and exporters](models/original/README.md) · [Godot license](third_party/godot/LICENSE.txt) · [Third-party notices](third_party/godot/COPYRIGHT.txt)
