# Canon CAPT LBP3010B installer for Ubuntu

Scripts for installing Canon CAPT driver v2.71 for LBP3010/LBP3018/LBP3050 printers on Ubuntu-based systems.

The driver archive is downloaded from Canon's servers during installation.

## Quick start

```bash
git clone https://github.com/Misha105/canon-capt-lbp3010b-ubuntu-drivers.git
cd canon-capt-lbp3010b-ubuntu-drivers
sudo bash scripts/install_canon_lbp3010b.sh
```

## Requirements

- Ubuntu-based system with `apt`
- USB printer with ID `04a9:26da` (check with `lsusb`)
- Printer powered on during installation
- Internet access

## What the scripts do

**Installer:**
- Removes any leftover helper files from previous runs
- Removes existing CUPS queue and CAPT registration for this printer
- Removes duplicate auto-created USB queues
- Removes Canon CAPT packages if already installed
- Downloads and installs Canon CAPT v2.71
- Creates CUPS queue pointing to `ccp://localhost:59787`
- Registers the printer device in CAPT
- Loads `usblp` kernel module and makes it persist across reboots
- Installs recovery helpers for boot, suspend/resume, and USB replug events

**Uninstaller:**
```bash
sudo bash scripts/uninstall_canon_lbp3010b.sh
```
Removes the queue, CAPT registration, Canon packages, and all helper files. Does not touch system packages like cups, libc, etc.

## Duplicate printers in Settings

Desktop environments may auto-create a USB printer entry when the printer is turned on. The installer removes these duplicates and keeps the managed CAPT queue.

## Notes

- Canon CAPT is legacy software. CUPS warns that classic driver-based setup is deprecated.
- The installer checks for two `ccpd` processes as a sanity check. Always print a test page.
- Secure Boot: the driver uses the mainline `usblp` module. If it's blacklisted by your distro, check `dmesg | grep usblp`.

## Files

- `scripts/install_canon_lbp3010b.sh` — installer
- `scripts/uninstall_canon_lbp3010b.sh` — uninstaller
- `scripts/lib/capt_common.sh` — shared functions

---

## Установка на Ubuntu

Скрипты для установки драйвера Canon CAPT v2.71 для принтеров LBP3010/LBP3018/LBP3050.

Архив драйвера скачивается с серверов Canon во время установки.

### Установка

```bash
git clone https://github.com/Misha105/canon-capt-lbp3010b-ubuntu-drivers.git
cd canon-capt-lbp3010b-ubuntu-drivers
sudo bash scripts/install_canon_lbp3010b.sh
```

### Требования

- Ubuntu-подобная система с `apt`
- USB-принтер с ID `04a9:26da` (проверить через `lsusb`)
- Принтер включён во время установки
- Доступ в интернет

### Что делают скрипты

**Установщик:**
- Удаляет вспомогательные файлы от предыдущих запусков
- Удаляет существующую очередь CUPS и регистрацию CAPT
- Удаляет дубликаты автоматически созданных USB-очередей
- Удаляет пакеты Canon CAPT, если уже установлены
- Скачивает и устанавливает Canon CAPT v2.71
- Создаёт очередь CUPS на `ccp://localhost:59787`
- Регистрирует устройство принтера в CAPT
- Загружает модуль `usblp` и сохраняет его загрузку после перезагрузки
- Устанавливает скрипты восстановления после загрузки, сна и переподключения USB

**Удаление:**
```bash
sudo bash scripts/uninstall_canon_lbp3010b.sh
```
Удаляет очередь, регистрацию CAPT, пакеты Canon и все вспомогательные файлы. Системные пакеты (cups, libc и т.д.) не удаляются.

### Дубликаты принтера в настройках

Графическая среда может автоматически создавать USB-очередь при включении принтера. Установщик удаляет такие дубликаты и оставляет управляемую CAPT-очередь.

### Примечания

- Canon CAPT — legacy-драйвер. CUPS предупреждает об устаревании классической настройки через драйверы.
- Установщик проверяет наличие двух процессов `ccpd`. Обязательно распечатайте тестовую страницу.
- Secure Boot: драйвер использует модуль `usblp` из основного ядра. Если он заблокирован, проверьте `dmesg | grep usblp`.