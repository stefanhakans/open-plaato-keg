# Connecting a Plaato Keg

A Plaato Keg connects to the server over your Wi-Fi. You tell it, once, which Wi-Fi to join and where the server is.

You need: the server running and its address (for example `192.168.1.50`, the computer or Raspberry Pi running Open Plaato Keg), your Wi-Fi name and password, and a phone.

## Before you start

- The keg only works on **2.4 GHz** Wi-Fi. If your router has separate 2.4 GHz and 5 GHz names, use the 2.4 GHz one. If both bands share one name, that is normally fine.
- Give the server a **fixed address** (an address reservation in your router). The keg remembers the address you give it; if the server's address changes, the keg can no longer find it.
- Choose a **token** for the keg: 32 characters, only `0-9` and `a-f`. It identifies the keg, so each keg needs its own. You can make one with `openssl rand -hex 16` (Mac and Linux) or `[guid]::NewGuid().ToString('N')` (Windows PowerShell), or paste a UUID from any generator and remove the dashes.

## 1. Put the keg in setup mode

1. Power the keg. All three lights blink slowly.
2. Turn it over, take out the yellow reset key and press it into the hole marked **Reset** for about 5 seconds (a weak fridge magnet on the two pins under the hole also works).
3. The lights go off and come back on. The keg now broadcasts its own Wi-Fi named `PLAATO-XXXXX`.

## 2. Send it the settings

On your phone, join the `PLAATO-XXXXX` Wi-Fi (if the phone says there is no internet, stay connected). Then open **one** of these in the phone's browser:

**A. The form:** `http://192.168.4.1`. Fill in the Wi-Fi name and password, the token, the server's address as **Host**, and `1234` as **Port**. The form's port defaults to 80, so change it. Tap **Apply**.

**B. A link (more reliable):** type or paste this address, with your values:

```
http://192.168.4.1/config?ssid=My%20Wifi&pass=my_password&blynk=00000000000000000000000000000001&host=192.168.0.123&port=1234
```

It answers `{"status":"ok","msg":"Configuration saved"}`.

In a link, some characters must be written as codes:

| Character | Write it as |
|---|---|
| space | `%20` |
| `&` | `%26` |
| `#` | `%23` |
| `+` | `%2B` |
| `%` | `%25` |
| å ä ö | `%C3%A5` `%C3%A4` `%C3%B6` |

The form sometimes saves the settings without the keg ever connecting to your server (a typo or an auto-corrected word is easy to miss); the link has worked every time we used it.

## 3. Check that it connected

Switch your phone back to your home Wi-Fi and open `http://<server address>:8085`. Within a minute or two the keg appears under **Kegs**. Give it a name in **Configure → Scale Setup**, set its empty keg weight and tare it, and link it to a tap in **Configure → Tap Setup**.

The keg reports every few seconds. If its card shows **Offline**, it has stopped reporting; see [Troubleshooting](troubleshooting.md).

## Several kegs

Do the same for each keg with its own token. The token is the keg's name inside the server, so keep a list.

## Starting over

Reset the keg again (step 1) and send it new settings. Its token can stay the same; the server then recognizes it and keeps its saved names and settings.
