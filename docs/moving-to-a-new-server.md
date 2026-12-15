# Moving to a new server

Use this when you move the server to another computer, for example from a laptop to a Raspberry Pi, or after reinstalling it. Your taps, beverages, keg names and beer details, tap handle images, logo and settings come along. Measured history (the History charts) stays on the old server.

## 1. Export from the old server

1. Open **Configure → System → Backup**.
2. Tick **Include API keys and login tokens** if you use Brewfather, Grainfather or Watchtower and want them to keep working (keep the file private). Otherwise leave it off.
3. Click **Export backup**. A file named `open-plaato-keg-backup-<date>.json` is saved.

## 2. Set up the new server

Install it (for the Raspberry Pi: [Running the server on a Raspberry Pi](raspberry-pi.md)) and open its web interface. Give the new server a fixed address in your router.

## 3. Import on the new server

1. Open **Configure → System → Backup → Choose backup file…** and pick the file.
2. Check the preview: it lists how many taps, beverages and kegs the file holds. Nothing has changed yet.
3. Click **Import now** and confirm. Items in the backup are added or replace their namesakes, and nothing else is deleted.

## 4. Point the kegs at the new server

A keg remembers the server's address, so each keg needs its settings sent again, with the **same token** and the new server's address as host (see [Connecting a Plaato Keg](keg-setup.md), step 2). Using the same token matters: the server recognizes the keg and the names and beer details from the backup apply to it at once.

Your keg's token is its ID in the web interface (Scale Setup) and in `http://<server>:8085/api/kegs`.

## 5. Switch the old server off

Stop the old server once the kegs show up on the new one. Two servers running with the same data can confuse things, and the kegs only talk to one of them.

## Taking a safety copy only

The same Export button works as a backup: save the file somewhere safe. The Raspberry Pi setup also keeps a backup before every update in `data/backups/`.
