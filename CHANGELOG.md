# Changelog

## 2026-12-10

### 🔌 Tunnel ein und aus
- **xray-on bricht ohne laufendes Xray ab:** Lauscht der lokale SOCKS-Port von Xray nicht, schaltet `xray-on` den Tunnel nicht mehr ein, ruft `xray-off` auf und endet mit Fehlercode 1.
  - Vorher meldete es "tunnel ACTIVE" und leitete alle WLAN-Geräte in einen toten Tunnel, bis jemand `xray-off` aufrief.
  - Die Meldung nennt, wo man nachsehen soll (Xray-Version, Startskript, Systemprotokoll).
  - Schalter in Weboberflächen, die den Fehlercode auswerten, zeigen den Fehlschlag damit richtig an.

### ⚠️ Nach dem Update
- **Fremdes Xray-Paket:** Wird das Paket `xray-core` aus der Firmware-Paketquelle (nach-)installiert, überschreibt es das festgelegte Xray und das Startskript. Prüfen mit `xray version`, bei einer alten Version `sh scripts/install.sh` erneut ausführen.

### 🚧 Grenzen
- **Nur der lokale Port wird geprüft:** Ist der Server nicht erreichbar (z. B. Port am Heimrouter zu), lauscht Xray trotzdem und der Tunnel geht an, die Geräte haben dann kein Internet. In dem Fall `xray-off`.

### ✅ Qualität
- 15 Tests (`sh tests/xray-on.test.sh`).
