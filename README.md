# Purrsuit

A small cat that lives on your screen, in constant pursuit of your cursor. For Mac and Windows.

![An orange kitten runs after the cursor, sits down beside it, and purrs when stroked](docs/purrsuit.gif)

It never gets in the way: clicks go straight through it. Purrsuit needs no permissions, no
account and no internet connection.

## Install

**[Download for Mac](https://github.com/abdussamiakanda/purrsuit/raw/main/dist/Purrsuit-mac.zip)** · **[Download for Windows](https://github.com/abdussamiakanda/purrsuit/raw/main/dist/Purrsuit.exe)**

Purrsuit is free and not signed with a paid developer certificate, so your computer will warn
you the first time you open it. The steps below get you past that, once.

### Mac

Needs macOS 14 or later, on Apple silicon or Intel.

1. Download [Purrsuit-mac.zip](https://github.com/abdussamiakanda/purrsuit/raw/main/dist/Purrsuit-mac.zip) and double-click it to unpack it.
2. Drag **Purrsuit** into your **Applications** folder.
3. Open it. macOS says it could not verify the app. Click **Done**, not Move to Trash.
4. Open **System Settings → Privacy & Security**, scroll down to the message about Purrsuit,
   and click **Open Anyway**.

The cat appears next to your cursor, and a cat icon appears in the menu bar.

<details>
<summary>Prefer the Terminal?</summary>

This does the same as steps 3 and 4:

```sh
xattr -dr com.apple.quarantine /Applications/Purrsuit.app
open /Applications/Purrsuit.app
```
</details>

### Windows

Needs 64-bit Windows 10 or 11. There is nothing to install: Purrsuit is a single file.

1. Download [Purrsuit.exe](https://github.com/abdussamiakanda/purrsuit/raw/main/dist/Purrsuit.exe) and put it somewhere it can stay, such as your Documents folder.
2. Double-click it. If Windows shows "Windows protected your PC", click **More info**, then
   **Run anyway**.

The cat appears next to your cursor, and a cat icon appears in the taskbar, by the clock. If
you don't see the icon, click the **^** arrow there.

### Uninstall

Turn off **Open at Login** in the cat's menu if you had it on, choose **Quit Purrsuit**, and
delete the app. Your settings are all that is left behind. To remove those too:

- Mac: run `defaults delete io.github.abdussamiakanda.purrsuit` in the Terminal.
- Windows: run `reg delete HKCU\Software\Purrsuit /f` in the Command Prompt.

## Living with the cat

| If you… | the cat… |
|---|---|
| move the cursor | runs after it, and sits down when it gets there |
| rub the cursor over it | shuts its eyes and purrs |
| wiggle the cursor near it | crouches, then pounces |
| leave it alone | washes, yawns, settles down and falls asleep |
| come back after a while | stretches first, then follows |

Now and then it will ignore you, because it's a cat.

Click the cat icon in the menu bar or taskbar to change the coat, size, speed or sound, to make
it **stay** where it is, or to have it **open at login**.

![The eleven coats: orange, brown and silver tabby, black, white, tuxedo, blue-grey, calico, tortoiseshell, Siamese and cream](docs/coats.png)

## Build it yourself

**Mac.** You need Apple's free Command Line Tools (`xcode-select --install`), not Xcode.

```sh
git clone https://github.com/abdussamiakanda/purrsuit.git
cd purrsuit
mac/build.sh
open mac/build/Purrsuit.app
```

An app you build yourself opens without the warning.

**Windows.** You need the free [Build Tools for Visual Studio](https://visualstudio.microsoft.com/visual-cpp-build-tools/)
with the "Desktop development with C++" option.

```bat
git clone https://github.com/abdussamiakanda/purrsuit.git
cd purrsuit
windows\build.bat
windows\build\Purrsuit.exe
```

**Both downloads at once, on a Mac.** This makes the Mac and the Windows version in the `dist`
folder. For the Windows one you also need [Zig](https://ziglang.org), a compiler that can build
Windows programs on a Mac.

```sh
brew install zig
./release.sh
```

## How it works

There are no pictures of the cat anywhere in the app. It is a 3D shape described by maths,
which the graphics chip draws afresh for every frame. That is why it can face any direction and
move smoothly between poses.

| | Mac (Swift, Metal) | Windows (C++, Direct3D 11) |
|---|---|---|
| What the cat does | `mac/Sources/CatBrain.swift` | `windows/CatBrain.h` |
| Poses and coats | `Pose.swift`, `Coat.swift` | `Pose.h` |
| Skeleton | `Rig.swift` | `Rig.h` |
| Shape, fur and light | `CatShader.swift` | `Cat.hlsl` |
| Drawing | `CatRenderer.swift` | `CatRenderer.h` |
| Sounds | `Sounds.swift` | `SoundBox.h` |
| Window and menu | `main.swift` | `main.cpp` |

The two versions behave and look the same, so a change to one belongs in the other as well.
The first four rows translate line for line.

To add a coat, add an entry to the list in `Coat.swift` and `Pose.h`. The menu picks it up.

Checks: on the Mac, run `mac/build/Purrsuit.app/Contents/MacOS/Purrsuit` with `--soak`,
`--headings`, `--sounds` or `--preview FOLDER`. On Windows, run `Purrsuit.exe --test FOLDER`.

## Sounds

Every sound is a recording of a real cat, shared by its owner as public domain (CC0). See
[Sounds/CREDITS.md](Sounds/CREDITS.md).

## Licence

Copyright © 2026 Md Abdus Sami Akanda

Purrsuit is free software under the [GNU General Public License, version 3](LICENSE). You may
use, change and share it. If you share a changed version, you must share its code under the
same licence. The recordings in `Sounds/` are public domain.
