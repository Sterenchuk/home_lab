# S1 USB vault: encrypted flash drives

**Status:** in progress | **Date:** 2026-12-22 | **Plan:** [todo/secrets.md](../../todo/secrets.md) (S1)

---

## Goal

Two 8 GB USB drives that hold the KeePassXC vault (`vault.kdbx`), the disaster copy of every password, key and recovery code. One stays at home, one goes to another building.

## Layout

| Drive | LUKS mapper name | Filesystem label | Where it lives |
| ----- | ---------------- | ---------------- | -------------- |
| USB 1 | `vault1`         | `vault1`         | home           |
| USB 2 | `vault2`         | `vault2`         | offsite        |

Each drive is LUKS2 over the whole device (no partition table), with ext4 inside. Two layers of encryption: the LUKS passphrase opens the drive, the KeePassXC passphrase opens `vault.kdbx`.

Note: LUKS + ext4 opens on Linux only. The Windows portable KeePassXC from the plan can't read these drives.

## Wipe and encrypt (done 2026-12-22, on the Fedora laptop)

Check the device names first. `/dev/sda` and `/dev/sdb` were the USB drives on this run; they can differ next time.

```bash
lsblk -o NAME,SIZE,MODEL,TRAN,FSTYPE,MOUNTPOINTS   # find the USB drives (TRAN = usb)
```

USB 1:

```bash
sudo wipefs -a /dev/sda                               # remove old partition table / filesystem signatures
sudo cryptsetup luksFormat --type luks2 /dev/sda      # type YES in capitals, then the LUKS passphrase
sudo cryptsetup open /dev/sda vault1                  # unlock to /dev/mapper/vault1
sudo mkfs.ext4 -L vault1 /dev/mapper/vault1
sudo cryptsetup close vault1
```

USB 2:

```bash
sudo wipefs -a /dev/sdb
sudo cryptsetup luksFormat --type luks2 /dev/sdb
sudo cryptsetup open /dev/sdb vault2
sudo mkfs.ext4 -L vault2 /dev/mapper/vault2
sudo cryptsetup close vault2
```

## Open and close a drive

```bash
sudo cryptsetup open /dev/sda vault1
sudo mkdir -p /mnt/vault1
sudo mount /dev/mapper/vault1 /mnt/vault1
sudo chown "$USER": /mnt/vault1      # first time only: a fresh ext4 root belongs to root

# ... work with the files ...

sudo umount /mnt/vault1
sudo cryptsetup close vault1
```

GNOME also asks for the passphrase and mounts it under `/run/media/$USER/vault1` when you plug the drive in.

## Check

```bash
sudo cryptsetup luksDump /dev/sda | head -20   # Version: 2, keyslot 0 in use
lsblk -f                                       # crypto_LUKS on the USB, ext4 inside once open
```

## Next

- Create `vault.kdbx` in KeePassXC (Argon2id, 2–3 s unlock, password only).
- Copy it, the KeePassXC AppImage and a `README.txt` onto both drives.
- Optional: back up the LUKS headers (`cryptsetup luksHeaderBackup`) and keep them in the vault on the other drive.
