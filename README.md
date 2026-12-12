![Unraid](https://img.shields.io/badge/Unraid-7.4.1%20Tested-orange?style=for-the-badge)
![Shell](https://img.shields.io/badge/Shell-Bash-blue?style=for-the-badge&logo=gnubash&logoColor=white)
![Architecture](https://img.shields.io/badge/ARCH-x86__64-blueviolet?style=for-the-badge)
![Status](https://img.shields.io/badge/Status-Reference%20Tested-brightgreen?style=for-the-badge)

[![🇩🇪 Deutsch](https://img.shields.io/badge/lang-DE-blue)](./README.md)
[![🇬🇧 English](https://img.shields.io/badge/lang-EN-red)](./docs/README-EN.md)
![Stars](https://img.shields.io/github/stars/topa-LE/unraid-array-serial)

# 🗄️ Unraid Serial – Eindeutige Gerätezuordnung

**Stabile, lesbare und reproduzierbare Laufwerksidentitäten für das NAS-Unraid-OS.**

> ### Über Unraid
>
> **[Unraid OS](https://unraid.net/)** ist ein flexibles Betriebssystem für selbst gehostete Server und Network-Attached Storage (NAS). Es ermöglicht unter anderem den Aufbau von Arrays und Pools mit unterschiedlichen Laufwerken und bietet darüber hinaus eine Plattform für Docker-Anwendungen und virtuelle Maschinen.
>
> **Unraid Serial** ergänzt diese Plattform um stabile, lesbare und reproduzierbare Geräteidentitäten für Array-Laufwerke, Pools und Boot-Geräte.

Unraid Serial erzeugt aus verifizierten Hardwaremerkmalen stabile Gerätekennungen für SATA/ATA-, USB-SATA- und NVMe-Laufwerke.

Die Kennungen werden über Udev in den laufenden Unraid-Betrieb integriert und durch eine servereigene **Identity-Baseline** gegen unbeabsichtigte Identitätsänderungen abgesichert.

Das Projekt enthält zusätzlich einen getrennten Identitätspfad für den Unraid-USB-Bootstick, Werkzeuge zur kontrollierten Migration bestehender Array- und Pool-Zuweisungen sowie persistente Boot-Diagnosefunktionen.

> [!IMPORTANT]
> Dieses Projekt verändert beziehungsweise ergänzt Geräteidentitäten, die Unraid für persistente Laufwerkszuweisungen verwenden kann. Bestehende Systeme müssen deshalb vor der Aktivierung eindeutig geprüft beziehungsweise kontrolliert migriert werden.

---

## 🧭 Projekt-Navigation

<table width="837">
<tr>
<td width="279" align="center"><a href="#-projektstatus"><img src="docs/assets/navigation/status.svg" width="279" alt="Projektstatus"/></a></td>
<td width="279" align="center"><a href="#-ziel-des-projekts"><img src="docs/assets/navigation/target.svg" width="279" alt="Projektziel"/></a></td>
<td width="279" align="center"><a href="#-sicherheitsprinzip"><img src="docs/assets/navigation/security.svg" width="279" alt="Sicherheit"/></a></td>
</tr>
<tr>
<td width="279" align="center"><a href="#-unterstützte-persistente-identitätsquellen"><img src="docs/assets/navigation/identity.svg" width="279" alt="Identitätsquellen"/></a></td>
<td width="279" align="center"><a href="#-udev-regeln"><img src="docs/assets/navigation/udev.svg" width="279" alt="Udev-Regeln"/></a></td>
<td width="279" align="center"><a href="#-boot-ablauf"><img src="docs/assets/navigation/boot.svg" width="279" alt="Boot-Ablauf"/></a></td>
</tr>
<tr>
<td width="279" align="center"><a href="#-installation"><img src="docs/assets/navigation/install.svg" width="279" alt="Installation"/></a></td>
<td width="279" align="center"><a href="#-dokumentation"><img src="docs/assets/navigation/docs.svg" width="279" alt="Dokumentation"/></a></td>
<td width="279" align="center"><a href="#-repository-struktur"><img src="docs/assets/navigation/repository.svg" width="279" alt="Repository"/></a></td>
</tr>
<tr>
<td width="279" align="center"><a href="#-wichtiger-hinweis-zu-migrationen"><img src="docs/assets/navigation/migration.svg" width="279" alt="Migrationen"/></a></td>
<td width="279" align="center"><a href="#-getestete-referenz"><img src="docs/assets/navigation/reference.svg" width="279" alt="Referenzsysteme"/></a></td>
<td width="279" align="center"><a href="#-weiterführende-informationen"><img src="docs/assets/navigation/info.svg" width="279" alt="Weitere Informationen"/></a></td>
</tr>
</table>

---

## 🚦 Projektstatus

Der Entwicklungsstand wurde unter **Unraid 7.3.2** mit bestehenden Array-/Pool-Konfigurationen und Reboot-Tests sowie unter **Unraid 7.3.3** mit einer vollständigen GitHub-Erstinstallation auf einem neuen Server getestet.

Verifiziert wurden unter anderem:

- direkte SATA/ATA-Laufwerke
- SATA-Laufwerke hinter USB-SATA-Bridges
- NVMe-Laufwerke
- Partitionen unterstützter Laufwerke
- persistente Udev-Regeln über einen Reboot
- servereigene Identity-Baseline
- separater persistenter Flash-ID-Pfad
- Zwei-Phasen-Migration von Array-Zuweisungen
- Reboot-Persistenz eines Arrays mit Parität und sieben Datenplatten
- Pool-ID-Migrationsmechanismen im Projekt
- idempotenter Installations-Orchestrator

**👉 Der zentrale Installations- und Update-Einstiegspunkt ist:**

```bash
curl -fsSL https://raw.githubusercontent.com/topa-LE/unraid-array-serial/main/scripts/bootstrap.sh | bash
```

**👉 Ein erfolgreicher Lauf endet mit:**

```text
===== INSTALLATION ERFOLGREICH =====
BEREIT_FUER_REBOOT
```

> [!NOTE]
> **Unraid 7.3.3:** GitHub-Erstinstallation mit sieben Datenlaufwerken erfolgreich abgeschlossen. Der Reboot-Test steht noch aus. Die bisherigen Array-/Migrations- und Reboot-Referenztests erfolgten unter Unraid 7.3.2.

---

## 🎯 Ziel des Projekts

Linux-Gerätenamen wie:

```text
/dev/sda
/dev/sdb
/dev/sdc
/dev/nvme0n1
```

sind keine dauerhaft geeigneten Geräteidentitäten.

Ihre Zuordnung kann sich durch Bootreihenfolge, Controller, USB-Bridges oder Änderungen an der Hardwareerkennung verändern.

Unraid Array Serial trennt deshalb konsequent zwischen:

> **1 · Linux-Gerätename**
>
> Flüchtige Bezeichnung des aktuell erkannten Blockgeräts, z. B. `/dev/sda`.
>
> **2 · Hardwareidentität**
>
> Die tatsächlich vom Gerät ermittelte Identität.
>
> **3 · Projekt-ID**
>
> Die daraus erzeugte stabile und lesbare Geräte-ID.
>
> **4 · Unraid-Zuweisung**
>
> Die von Unraid gespeicherte Zuordnung des Geräts.
>
> **5 · Identity-Baseline**
>
> Die explizit autorisierte, servereigene Identität.

Eine Geräte-ID wird nicht allein deshalb persistent freigegeben, weil sie technisch erzeugt werden kann.

---

## 🛡️ Sicherheitsprinzip

Das Projekt arbeitet nach einem **Fail-Closed-Prinzip**.

Bei fehlender, widersprüchlicher oder mehrdeutiger Hardwareidentität soll die Verarbeitung stoppen, anstatt eine persistente Gerätezuordnung zu erraten.

Vor der erstmaligen Baseline-Erstellung werden bestehende Array- und Pool-Zuweisungen durch den Activation-Preflight geprüft.

Eine bereits vorhandene gültige Baseline wird vom Installations-Orchestrator **nicht automatisch ersetzt**.

> [!WARNING]
> Eine notwendige Migration darf niemals dadurch umgangen werden, dass eine neue Baseline über bestehende, noch nicht migrierte Unraid-Zuweisungen gelegt wird.

---

## 🧬 Unterstützte persistente Identitätsquellen

<table width="837">
<tr>
<th width="160" align="left">Quelle</th>
<th width="457" align="left">Bedeutung</th>
<th width="220" align="right">Baseline-fähig</th>
</tr>
<tr>
<td width="160" align="left"><code>ATA</code></td>
<td width="457" align="left">direkte ATA/SATA-Hardwareidentität</td>
<td width="220" align="right">Ja</td>
</tr>
<tr>
<td width="160" align="left"><code>USB_SAT</code></td>
<td width="457" align="left">ATA/SAT-Identität hinter USB-SATA</td>
<td width="220" align="right">Ja</td>
</tr>
<tr>
<td width="160" align="left"><code>NVME</code></td>
<td width="457" align="left">native NVMe-Hardwareidentität</td>
<td width="220" align="right">Ja</td>
</tr>
<tr>
<td width="160" align="left"><code>CACHE</code></td>
<td width="457" align="left">vorher verifizierter Fallback</td>
<td width="220" align="right">Nein</td>
</tr>
<tr>
<td width="160" align="left"><code>FLASH</code></td>
<td width="457" align="left">separater Unraid-Bootstick-Pfad</td>
<td width="220" align="right">Separate Behandlung</td>
</tr>
</table>

`CACHE` ist bewusst nicht für die persistente Identity-Baseline zugelassen.

Der Unraid-Bootstick wird ebenfalls nicht in die normale Laufwerks-Baseline aufgenommen. Er besitzt einen eigenen isolierten Flash-ID-Pfad.

Mehr dazu:

➡️ [Identity-Modell](docs/IDENTITY-MODEL.md)

---

## ⚙️ Udev-Regeln

<table width="837">
<tr>
<th width="261" align="left">Regel</th>
<th width="576" align="left">Aufgabe</th>
</tr>
<tr>
<td width="261" align="left"><code>59-array-serial.rules</code></td>
<td width="576" align="left">autorisierte Whole-Disk-Identitäten für SATA/ATA, USB-SATA und NVMe</td>
</tr>
<tr>
<td width="261" align="left"><code>61-array-serial-nvme.rules</code></td>
<td width="576" align="left">erneute NVMe-Normalisierung nach der systemweiten Regel 60</td>
</tr>
<tr>
<td width="261" align="left"><code>62-array-serial-partitions.rules</code></td>
<td width="576" align="left">stabile Identität für Partitionen</td>
</tr>
<tr>
<td width="261" align="left"><code>63-array-serial-nvme-links.rules</code></td>
<td width="576" align="left">zusätzliche stabile NVMe-by-id-Links</td>
</tr>
<tr>
<td width="261" align="left"><code>64-array-serial-flash.rules</code></td>
<td width="576" align="left">isolierte Identität des Unraid-Bootsticks</td>
</tr>
</table>

Die Regeln werden aus der persistenten Projektinstallation bei jedem Boot wieder in das Unraid-Laufzeitsystem eingebracht.

---

## 🚀 Boot-Ablauf

Der persistente Boot-Ablauf wird über:

```text
/boot/config/go
```

eingebunden.

Die Projektkomponenten sind:

```text
boot-log.sh
boot-capture.sh
install-boot.sh
install-flash-id.sh
```

`install-boot.sh` installiert die Laufwerksregeln und initialisiert nur Geräte, deren ermittelte Identität zur gültigen servereigenen Baseline passt.

`install-flash-id.sh` behandelt ausschließlich das physische Laufwerk, auf dem `/boot` liegt.

Der Bootstick bleibt damit technisch vom normalen Array-/Pool-Identity-Pfad getrennt.

---

## 📦 Installation

### GitHub-Bootstrap

Installation und Update direkt aus dem offiziellen Repository
(auf dem Unraid-Server als `root`):

~~~bash
curl -fsSL https://raw.githubusercontent.com/topa-LE/unraid-array-serial/main/scripts/bootstrap.sh | bash
~~~

Der Bootstrap lädt die Projektdateien auf den persistenten
Unraid-Bootstick und startet anschließend den Installations-Orchestrator.

Die Installation ersetzt keine erforderliche Migration bestehender
Array- oder Pool-Zuweisungen.

### Manueller Orchestrator-Aufruf (Wartung und Entwicklung)

Alternativ zum GitHub-Bootstrap müssen die Projektdateien zunächst vollständig unter:

```text
/boot/config/custom/array-serial/
```

auf dem Unraid-Zielsystem vorhanden sein.

Danach wird als `root` ausgeführt:

```bash
/bin/bash /boot/config/custom/array-serial/unraid-orchestrator.sh
```

> [!IMPORTANT]
> `unraid-orchestrator.sh` lädt das Git-Repository nicht selbst herunter und synchronisiert es nicht selbst. Der Orchestrator setzt voraus, dass die aktuellen Projektdateien bereits vollständig im Projektverzeichnis vorhanden sind.

Bei bestehenden Array- beziehungsweise Pool-Zuweisungen gelten die kontrollierten Sicherheits- und Migrationsprüfungen.

Auf einem vollständig unkonfigurierten neuen Unraid-Server ohne gespeicherte Array-/Pool-Zuweisungen kann der gesonderte New-Server-Pfad nach erfolgreicher Geräteprüfung automatisch eine servereigene Identity-Baseline erstellen. Dieser Ablauf wurde unter Unraid 7.3.3 erfolgreich getestet.

Die vollständige Anleitung befindet sich unter:

➡️ [Installation und Update](docs/INSTALLATION.md)

---

## 📚 Dokumentation

<table width="837">
<tr>
<th width="261" align="left">Dokument</th>
<th width="576" align="left">Inhalt</th>
</tr>
<tr>
<td width="261" align="left"><a href="docs/ARCHITECTURE.md">Architektur</a></td>
<td width="576" align="left">Komponenten, Sicherheitsgrenzen und Datenfluss</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/INSTALLATION.md">Installation</a></td>
<td width="576" align="left">Installation, Update und Reboot-Kontrolle</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/IDENTITY-MODEL.md">Identity-Modell</a></td>
<td width="576" align="left">Hardwareidentität, Projekt-ID und Baseline</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/FLASH-ID.md">Flash-ID</a></td>
<td width="576" align="left">separater Identitätspfad des Bootsticks</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/MIGRATION.md">Migration</a></td>
<td width="576" align="left">Array- und Pool-ID-Migration</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/RECOVERY.md">Recovery</a></td>
<td width="576" align="left">Fehlerfälle, Backups und Wiederherstellung</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/HISTORY.md">Historie</a></td>
<td width="576" align="left">Entwicklung und wichtige Meilensteine</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/ARRAY-ID-MIGRATION-DEVELOPMENT.md">Entwicklungsprotokoll</a></td>
<td width="576" align="left">historische technische Untersuchungen und Entwicklungstests</td>
</tr>
<tr>
<td width="261" align="left"><a href="docs/ARRAY-POOL-MIGRATION.md">Array- und Pool-Migration (EN)</a></td>
<td width="576" align="left">Erweiterter Migrationsablauf, MD-Runtime, Transaktionssicherheit und Abschlussprüfung</td>
</tr>
</table>

---

## 🗂️ Repository-Struktur

```text
unraid-array-serial/
├── README.md
├── config/
│   ├── README.md
│   └── verified-manufacturers.tsv
├── docs/
│   ├── ARCHITECTURE.md
│   ├── ARRAY-ID-MIGRATION-DEVELOPMENT.md
│   ├── FLASH-ID.md
│   ├── HISTORY.md
│   ├── IDENTITY-MODEL.md
│   ├── INSTALLATION.md
│   ├── MIGRATION.md
│   └── RECOVERY.md
├── reference/
│   └── unraid-7.3.2/
└── scripts/
    └── ...
```

`reference/` enthält Referenzmaterial des untersuchten Unraid-Standes.

Die produktive Projektlogik befindet sich unter `scripts/`.

---

## ⚠️ Wichtiger Hinweis zu Migrationen

Die Installation des Projekts und die Migration bestehender Unraid-Zuweisungen sind zwei unterschiedliche Vorgänge.

Wenn eine bestehende gespeicherte Unraid-ID nicht bereits der erwarteten Projekt-ID entspricht, darf nicht einfach eine neue Baseline darübergelegt werden.

In diesem Fall muss zuerst der dafür vorgesehene Array-Migrationspfad verwendet werden:

~~~bash
/bin/bash /boot/config/custom/array-serial/unraid-orchestrator.sh --migrate-array
~~~

Nur wenn der Lauf erfolgreich mit `BEREIT_FUER_REBOOT` endet, wird Unraid normal neu gestartet:

~~~bash
reboot
~~~

Phase B wird nach dem Neustart automatisch über den persistenten Resume-Hook fortgesetzt. Interne Migrationsskripte müssen nicht manuell aufgerufen werden.

➡️ [Migration bestehender Geräte-IDs](docs/MIGRATION.md)

Bei der Array-Migration wird ein kontrollierter mehrphasiger Transaktionspfad verwendet. Die Entwicklungstests bestätigten die persistente Slot-Zuordnung nach dem Reboot.

Vorhandene Paritätsdaten werden dabei nicht ungeprüft als gültig markiert. Der sichere Migrationspfad verwendet eine Paritäts-Synchronisation, die vollständig durchlaufen muss.

---

## ✅ Getestete Referenz

Der aktuelle Installations-Orchestrator wurde auf einem **Unraid-7.3.2-System** mit bestehendem Array, Pools, NVMe, USB-SATA und USB-Bootstick vollständig ausgeführt und über einen normalen Reboot geprüft.

Nach dem Reboot wurden unter anderem bestätigt:

- alle vier persistenten Projekt-Hooks vorhanden
- Runtime-Udev-Regeln erneut installiert
- servereigene Identity-Baseline weiterhin gültig
- Baseline unverändert
- separater Flash-by-id-Link erneut vorhanden
- keine offene Array-Migrations-Resume-Datei
- Array anschließend normal gestartet

Damit ist der vollständige Installations-, Boot- und Reboot-Pfad des aktuellen Orchestrators auf dem Referenzsystem praktisch bestätigt.

---

## 📖 Weiterführende Informationen

Die Dokumente unter [`docs/`](docs/) beschreiben Architektur, Installation, Identity-Modell, Flash-ID, Migration, Recovery und Entwicklungshistorie im Detail.

Die historische Datei [ARRAY-ID-MIGRATION-DEVELOPMENT.md](docs/ARRAY-ID-MIGRATION-DEVELOPMENT.md) bleibt bewusst erhalten. Sie dokumentiert auch frühere Untersuchungen und verworfene Ansätze und ist daher als Entwicklungsprotokoll zu lesen.

---

## Lizenz

Dieses Projekt wird unter der **MIT-Lizenz** veröffentlicht.

Copyright © 2026 **topa-LE**

Siehe [`LICENSE`](./LICENSE) für den vollständigen Lizenztext.

## Updating an existing installation

Run the following command as root on your Unraid server
to synchronize the installed program files with GitHub:

```bash
curl -fsSL https://raw.githubusercontent.com/topa-LE/unraid-array-serial/main/scripts/bootstrap.sh | bash -s -- --update-only
```

The update-only mode:

- Downloads and validates the current repository scripts and Udev rules.
- Replaces outdated files and adds missing program files.
- Leaves identical files untouched.
- Verifies all deployed program files.
- Preserves array assignments, identity baseline, pool and share configuration.
- Does not execute the orchestrator, migrate disks or reload Udev rules.
- Does not require an array stop or immediate reboot.

Complete any pending migration or parity synchronization before updating.
Additional local files are not removed.

Updated boot-time rules take effect through the existing boot integration
on the next normal reboot. Disk replacement and identity migration remain
separate administrative operations.
