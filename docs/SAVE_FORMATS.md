# Oarfish — Save Formats & Data Integrity Specification

## 1. Overview

Save integrity is the foundational requirement of Oarfish. A user's Pokémon journey represents dozens or hundreds of hours of invested effort. This document defines the binary formats, size validations, conversion algorithms, atomic persistence rules, and backup protocols implemented in Oarfish.

---

## 2. Battery Save Formats (.sav & .dsv)

### 2.1 Game Boy Advance (GBA) Saves

GBA cartridges utilized four distinct hardware save chip architectures. mGBA dumps and loads these as raw binary images (`.sav`):

| Save Type | Typical Chip Size | Byte Count | Pokémon Titles Using This Type |
|---|---|---|---|
| **EEPROM 512B** | 4 Kbit | 512 bytes | Non-Pokémon games |
| **EEPROM 8KB** | 64 Kbit | 8,192 bytes | Non-Pokémon games |
| **SRAM 32KB** | 256 Kbit | 32,768 bytes | Common in early GBA titles & ROM hacks |
| **Flash 64KB** | 512 Kbit | 65,536 bytes | Early GBA titles |
| **Flash 128KB** | 1 Mbit | **131,072 bytes** | **Pokémon Ruby, Sapphire, Emerald, FireRed, LeafGreen** |

#### GBA Save Validation Rules:
1. Valid file sizes must match exactly: `512`, `8192`, `32768`, `65536`, or `131072` bytes.
2. Pokémon Generation III titles (*Ruby, Sapphire, Emerald, FireRed, LeafGreen*) and the vast majority of their ROM hacks (*e.g., Radical Red, Emerald Rogue, Unbound*) strictly mandate **131,072 bytes** (128 KB Flash).
3. If an imported GBA save is smaller than 128 KB for a Gen III title, it is flagged as potentially truncated or incompatible.

---

### 2.2 Nintendo DS (NDS) Saves: Raw .SAV vs .DSV

Nintendo DS games utilize SPI EEPROM or Flash memory chips ranging from 512 bytes up to 64 megabytes.

| Pokémon Title | Save Memory Type | Standard Raw Size |
|---|---|---|
| **Pokémon Diamond & Pearl** | 4 Mbit Flash | **524,288 bytes (512 KB)** |
| **Pokémon Platinum** | 4 Mbit Flash | **524,288 bytes (512 KB)** |
| **Pokémon HeartGold & SoulSilver** | 4 Mbit Flash | **524,288 bytes (512 KB)** |
| **Pokémon Black & White** | 4 Mbit Flash | **524,288 bytes (512 KB)** |
| **Pokémon Black 2 & White 2** | 4 Mbit Flash | **524,288 bytes (512 KB)** |

#### The DeSmuME / melonDS DSV Format:
- Many desktop emulators (such as DeSmuME) output `.dsv` files instead of raw `.sav` files.
- A `.dsv` file contains the exact raw save data followed by a 512-byte metadata footer.
- The footer begins with the distinctive ASCII magic sequence:
  ```
  |<--Fit concentric circles here to make this headline simpler-->|
  ```
  followed by an internal section block table.
- **DSV File Size for Gen IV/V Pokémon**: 
  $524,288 + 512 = 524,800$ bytes.

#### Conversion Algorithm (.dsv <--> .sav):

```
       [ User imports .dsv (524,800 bytes) ]
                         |
                         v
          Check last 512 bytes for Magic String:
    "|<--Fit concentric circles here to make this headline simpler-->|"
                         |
        +----------------+----------------+
        | Match Found                     | No Match
        v                                 v
Strip 512-byte footer             Validate standard size
Result: Raw .sav (524,288 bytes)  Keep as raw binary
```

- When exporting an NDS save, Oarfish allows the user to export as either **Standard Raw .SAV** (universal cartridge/emulator standard) or **DeSmuME .DSV** (with reconstructed footer).

---

## 3. Save States (.state)

- **Structure**: An emulator-specific binary memory dump capturing the virtual CPU registers, RAM, VRAM, timers, sound registers, and DMA channels.
- **Slot Architecture**:
  - Each instance maintains slots `0` through `4` plus a dedicated `quicksave.state`.
  - State files are accompanied by a companion `.meta.json` file storing:
    ```json
    {
      "slot": 1,
      "timestamp": 1732381200000,
      "playtimeSeconds": 14205,
      "coreIdentifier": "mgba_0.10.3",
      "gameHash": "e391f6a1...b2c8"
    }
    ```
- **Portability Warning**: Save states are strictly tagged to the core identifier and version. The UI warns users that save states cannot be transferred between different emulator types.

---

## 4. Atomic File Operations & Corruption Prevention

To prevent catastrophic save loss during sudden app termination or low power events:

```
[ New Save Data in Memory ]
             |
             v
1. Write to temporary file: "save.sav.tmp"
             |
             v
2. Flush OS buffers to physical disk: fsync()
             |
             v
3. Verify file size & SHA-256 integrity
             |
             v
4. Atomic rename: "save.sav.tmp" -> "save.sav"
```

In Android / Linux POSIX filesystems, `rename()` is atomic: either the old file exists or the new file exists; no intermediate partial state is ever visible.

---

## 5. Rolling Backup System

Every instance maintains an automatic rolling backup ledger:

1. **Pre-Import Backup**: Before any new save file is imported into an instance, the existing save is backed up as `backup_PREIMPORT_<timestamp>.sav`.
2. **Autosave Backups**: Up to 5 rolling historical checkpoints per instance are preserved. When a 6th checkpoint is generated, the oldest non-pinned backup is rotated out.
3. **Immutability of Backups**: Backups are written with read-only flags where possible and cataloged in the SQLite database with their SHA-256 checksums.
4. **Never Delete the Sole Save**: If an operation fails, the system strictly halts without deleting existing save records.
