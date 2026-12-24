---
description: Fixes for messages and problems in Nibble.
---

# If something goes wrong

## "This file isn't UTF-8 text"

The file uses an older text format, so Nibble opens it for reading only, to avoid damaging it. Convert it to UTF-8 in another editor to make changes.

## "Not saved"

Nibble couldn't write the file. The message gives the reason, such as a folder you don't have permission to change. Nibble keeps trying, so leave it open until the message goes away.

## The same note appears twice

It changed in Nibble and in another app at the same time, so Nibble kept both versions. Right-click each one and choose Show in Finder: the other app's version has "conflict" in its file name. Copy over anything you need, then trash the extra one.

## A note is missing from the list

Nibble lists only files ending in `.md`. It skips hidden files and links (symlinks) to files or folders elsewhere.

## macOS won't open the app

A copy that wasn't approved by Apple is blocked on other Macs. If you trust where it came from, try to open it once, then go to System Settings → Privacy & Security and choose Open Anyway.

## Something else

[Report a problem on GitHub](https://github.com/johndevplma/nibble/issues). Say what you did, what happened, and which versions of Nibble and macOS you have.
