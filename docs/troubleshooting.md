# Troubleshooting

## The keg never shows up

1. **Wi-Fi band:** the keg needs a **2.4 GHz** network.
2. **Wi-Fi name and password:** a typo means the keg can't join. In a setup link, special characters must be written as codes (see [Connecting a Plaato Keg](keg-setup.md)).
3. **Server address:** is it still the address you gave the keg? If the server's address changed, send the keg new settings. Reserve the server's address in your router so it stays put.
4. **Port:** the keg's port must be `1234`, not 80.
5. **Guest or IoT network:** the keg and the server must be able to reach each other.
6. **Look at the server's log.** A connecting keg leaves a line like `Registering socket for keg <token>`. No such line means the keg never reached the server. On Docker: `docker logs -t --tail 100 open_plaato_keg`. If you started the server yourself with `mix run`, the lines appear in that terminal. If a service manager runs it (systemd on Linux, launchd on a Mac, a Windows service), read its log: `journalctl -u <service name> -n 100` on Linux, the log file named in the launchd plist on a Mac.
7. Unplug the keg for 10 seconds, plug it back in and wait a minute.
8. Still nothing: reset it and send the settings again, using the link method.

## A keg card says "Offline"

The keg has sent nothing for a while (more than 90 seconds, heartbeats included). Check its power and Wi-Fi. When it's back the badge disappears. With **Keg offline** switched on under **Configure → System → Notifications** you also get a pop-up after 5 minutes, and another when it returns.

## The keg keeps reconnecting

**Configure → Scale Setup** shows the keg's **Wi-Fi signal** and how many times it connected in the last 24 hours. A signal below about 50% and more than a few connections a day point to a weak link: move the keg or the access point closer, or check for something in between. The History page can draw the signal over time (click "Wi-Fi signal %" in the legend).

## Unit or mode reverts after a power cut

The server tells the keg its unit and weight/volume mode when it reconnects, but only the ones you have set through **Scale Setup** since the server learned to do this. Open Scale Setup and click the unit and mode you want once (even if it's already selected).

## No pour notification

Turn on **Last pour** under **Configure → System → Notifications**, and keep a Tap List or Kegs page open: pop-ups appear on open pages. The keg has to report a pour as finished with its volume, and the weight has to have dropped by at least half of that volume, so very small pours and pressing on the scale don't count. The server logs every step (`Pour on keg …`), which shows why a pour was skipped.

## The History chart is empty

History is stored once a minute per keg, with the latest known values. A keg that was just connected needs a minute or two. Pick the keg and a time range with data.

## I can't open the web interface

- Is the server running? `docker compose -f docker-compose.pi.yaml ps` on the Pi.
- Use the server's address with port `8085`: `http://<address>:8085`.
- Phone and server must be on the same network.

## "Update now" is missing

The button needs an updater (Watchtower) connected, as in `docker-compose.pi.yaml`. On a server without Docker the page only reports that a newer release exists; update it from the command line. If the compose file is in use, open **Server Update → Updater connection** and check the address (`http://watchtower:8080`).

## Asking for help

Open an issue at <https://github.com/tinkernord/open-plaato-keg/issues> with: what you did, what you expected, what happened, the version shown at the top of **Configure → System** and the last lines of the log.
