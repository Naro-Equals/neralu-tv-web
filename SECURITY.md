# Seguridad — Neralu TV Launcher Web · Sello Neralu

Huella de autoría: `MN-TV-2026-7f3a91c4` (también en comentarios de
`index.html`, `install-tv.ps1` e `Instalar-Neralu-TV.bat`).

## Canal oficial único (anti-clones / anti-phishing)

- Web e instaladores: https://naro-equals.github.io/neralu-tv-web/
- Repositorio: https://github.com/Naro-Equals/neralu-tv-web
- Cualquier otra web que ofrezca «Neralu TV» con otro dominio es un clon:
  no descargues APK ni ejecutables de ahí; pueden traer malware.

## Hashes SHA-256 oficiales (v2.3.1)

| Archivo | SHA-256 |
|---|---|
| `Neralu-TV-Launcher-v2.3.1-release.apk` | `8843ca7c5ccb1c25d2ae7110e8abb3ae0ece7527c287db6f49c789b736e385cd` |
| `install-tv.ps1` | `cc48d39905f31fd683360cf7b6d58c10a10855daba4a4dccc5c67af8ee99342d` |
| `Instalar-Neralu-TV.bat` | `aec8d3aba86663b2dc5d625864adc9dafc2c3343f33c85560d53410f9936eab8` |

Verifica antes de ejecutar/instalar:

```powershell
Get-FileHash .\install-tv.ps1 -Algorithm SHA256
Get-FileHash .\Neralu-TV-Launcher-v2.3.1-release.apk -Algorithm SHA256
```

```bash
sha256sum Neralu-TV-Launcher-v2.3.1-release.apk
```

El `.bat` oficial ya verifica el SHA-256 de `install-tv.ps1` y se niega a
ejecutarlo si no coincide; el instalador verifica siempre el SHA-256 del APK
contra `version.json` (o el hash fijado de v2.3.1) antes de instalar, solo
acepta APK del canal oficial y valida IPs de red local, puertos y código de
emparejamiento. El workflow de Pages verifica el APK contra `version.json`
y publica `checksums-sha256.txt` en el sitio.

> Mantenimiento: si cambias `install-tv.ps1`, actualiza su hash en
> `Instalar-Neralu-TV.bat`, en `index.html` (`PS1_SHA256`) y en esta tabla.

## Reportar un problema

Abre un issue en el repositorio oficial (sin datos personales ni tokens).
Activa en GitHub: Secret scanning con Push protection, Dependabot alerts y
protección de la rama `main`.
