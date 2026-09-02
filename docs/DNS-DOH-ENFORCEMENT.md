# DNS / DoH-Enforcement — Mudi 7 (GL-E5800) + UCG-Fiber

> **Stand:** 2. September 2026 | **Firmware Mudi 7:** GL.iNet 4.10.0 (OpenWrt 23.05.4)
> **Ziel:** Alle Clients hinter der Mudi werden auf den lokalen AdGuard Home (AGH) gezwungen;
> AGH selbst löst verschlüsselt über **Mullvad DoH** auf — und zwar in **jedem** Pfad
> (5G, WG→UCGF, AWG, REALITY), ohne dass die eigene UCGF-DNS-Sperre den eigenen Resolver killt.

---

## 0. Kurzüberblick / TL;DR

Drei Ebenen greifen ineinander:

1. **Client-Enforcement (Mudi):** Kein Client darf an AGH vorbei nach außen DNS machen.
   - Plain-53 → GL-eigener DNS-Hijack auf AGH (Standard, `nft` chain `dns_redirect`)
   - DoT/DoQ (853) → eigener nft-Drop (`user_pre_forward`)
   - DoH (443) → HaGeZi-Bootstrap-Domain-Blocklist in AGH
2. **AGH-Upstream (Mudi):** Mullvad DoH (`https://doh.mullvad.net/dns-query`), Bootstrap fest verdrahtet.
3. **UCGF (Heim-Gateway):** blockt zonenweise 53 / 853 / DoH — **aber die VPN-Zone lässt Mullvad durch**
   (Mullvad-IP nicht in `GRP_DoH`, und es gibt **keine** `Block_DoH-App_VPN`-DPI-Regel).

**Netto:** Fremdes DoH ist überall dicht, nur der eigene Mullvad-Upstream kommt raus — auch im Tunnel.

---

## 1. Warum Mullvad (und nicht Cloudflare/Quad9/AdGuard/…)

Die UCGF-Firewall blockt in der **VPN-Zone**:
- `Block_DNS-Bypass_VPN` → Port **53 + 853** (Ziel-Gruppe `PG_DNS`)
- `Block_DoH_VPN` → die **DoH-Anbieter-IPs** in Gruppe `GRP_DoH`

Inhalt `GRP_DoH` (Stand 09/2026): `1.1.1.1 1.0.0.1 1.1.1.2 1.0.0.2 1.1.1.3 1.0.0.3
8.8.8.8 8.8.4.4 9.9.9.9 149.112.112.112 45.90.28.0/24 45.90.30.0/24 (NextDNS)
94.140.14.14 94.140.15.15 (AdGuard) 208.67.222.222 208.67.220.220 (OpenDNS)`.

**Entscheidender Befund:** Für die VPN-Zone existiert **keine** `Block_DoH-App_VPN`
(die DPI-basierte DoH-App-Erkennung läuft nur für Hotspot/Leo/Trusted/Untrusted).
→ In der VPN-Zone wird DoH **nicht** per DPI am Muster erkannt, sondern **nur** per IP-Liste `GRP_DoH`.

**Folge:** Ein DoH-Anbieter, dessen IP **nicht** in `GRP_DoH` steht, kommt durch die eigene Sperre.
Mullvad (`194.242.2.2`, `193.19.108.2`, v6 `2a07:e340::2`) ist nicht gelistet → funktioniert.
Verifiziert per tcpdump: im WG-Tunnel geht `192.168.8.4 → 194.242.2.2:443` über `wgclient3` raus
und bekommt Antwort (SYN-ACK). Cloudflare/Quad9 hingegen: SYN raus, keine Antwort = gedroppt.

> ⚠️ **Nicht** die gewählte Mullvad-IP jemals in `GRP_DoH` aufnehmen — sonst blockt man sich selbst.

---

## 2. AGH-Konfiguration (Mudi 7) — `/etc/AdGuardHome/config.yaml`

### 2.1 Upstream = Mullvad DoH (Hostname, NICHT IP-Literal!)
```yaml
  upstream_dns:
    - https://doh.mullvad.net/dns-query
```
**Fallstrick:** Das **IP-Literal** `https://194.242.2.2/dns-query` schlägt fehl
(`konnte nicht verwendet werden`), weil AGH ohne SNI-Hostname verbindet und Mullvads
Zertifikat (`*.mullvad.net`) nicht auf die nackte IP passt → TLS-Handshake bricht ab.
→ **Immer Hostname** verwenden; die IP wird über den Rewrite (2.3) verdrahtet.

### 2.2 Whitelist (sonst blockt HaGeZi den eigenen Resolver-Hostnamen)
AGH → Filter → Benutzerdefinierte Filterregeln:
```
@@||doh.mullvad.net^
```

### 2.3 Bootstrap fest verdrahtet (Rewrite) — schließt die Bootstrap-Achillesferse
Ohne das müsste AGH `doh.mullvad.net` per `bootstrap_dns` (1.1.1.1/1.0.0.1) auflösen —
was **im Tunnel an der UCGF (Port-53-Block) scheitert**. Mit dem Rewrite braucht AGH
**nie** einen Bootstrap-Lookup:
```yaml
  rewrites:
    - domain: doh.mullvad.net
      answer: 194.242.2.2
      enabled: true
    - domain: doh.mullvad.net
      answer: 2a07:e340::2
      enabled: true
```
**Fallstrick (AGH 0.107.78):** Jeder Rewrite braucht zwingend `enabled: true`.
Fehlt das Feld, setzt AGH beim nächsten Restart automatisch `enabled: false`
(= Rewrite still deaktiviert, `doh.mullvad.net` löst dann nicht mehr auf).
Nach jedem Edit prüfen, dass **genau ein** `enabled: true` pro Eintrag dasteht
(kein doppeltes/zurückgesetztes Feld).

### 2.4 Bekannte Schwäche / TODO
`fallback_dns` steht noch auf `1.1.1.1 / 9.9.9.9` — beide in `GRP_DoH`, greifen im Tunnel
also **nicht** als Fallback. Unkritisch (Fallback selten aktiv), aber inkonsistent.
Optional auf Mullvad-tauglichen Weg umstellen oder leeren.

### 2.5 Weitere relevante AGH-Settings (aus früherem Hardening)
- IPv6 deaktivieren = AN (keine AAAA-Records) → passt zu WAN-IPv6-Off
- DNSSEC = AN
- SafeSearch / Kindersicherung = AUS (Tarn-Profil: unauffälliges Consumer-DNS)
- Query-Log-Retention kurz + Client-IP anonymisiert (Reisegerät)
- Blocklist „HaGeZi Encrypted DNS Bypass": `https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/doh.txt`
  (nur Encrypted-DNS, **nicht** die -vpn-proxy-bypass-Variante — die würde eigene VPN-Domains treffen)

---

## 3. DoT/DoQ-Block (Port 853) — nftables (Mudi 7)

Datei: `/etc/nftables.d/10-custom-filter-chains.nft` (fw4-Include, wird bei jedem Reload geladen)
```nft
chain user_pre_forward {
    type filter hook forward priority -1; policy accept;
    iifname "br-lan" tcp dport 853 counter drop comment "Block DoT (TCP 853)"
    iifname "br-lan" udp dport 853 counter drop comment "Block DoQ (UDP 853)"
}
```
Scharfschalten: `fw4 check && fw4 reload`  (KEIN wireless-touch nötig).
Verify: `nft list chain inet fw4 user_pre_forward`  (Counter > 0 = greift; nur echte
LAN-Clients triggern die forward-Chain, Router-Selbsttest zählt nicht).

Persistenz: in `/etc/sysupgrade.conf` registriert →
```
/etc/nftables.d/10-custom-filter-chains.nft
```

---

## 4. Flash-Persistenz-Status (nach FW-Update prüfen)

| Komponente | Ort | Überlebt Flash? |
|---|---|---|
| AGH-Config (Upstream/Whitelist/Rewrite/Filter) | `/etc/AdGuardHome/config.yaml` | ✅ (in `/etc/`) |
| **AGH-Binary 0.107.78** | `/usr/bin/AdGuardHome` | ❌ **flash-volatil → Swap neu** (GL zieht auf .73 zurück) |
| nft-853-Block | `/etc/nftables.d/10-custom-filter-chains.nft` | ✅ + in `sysupgrade.conf` |
| GL-DNS-Hijack (Plain-53) | GL-Firmware-Standard | ✅ (kommt von GL) |

> Nach jedem FW-Update: AGH-Binary-Swap auf .78 (sonst liest .73 die Schema-34-Config nicht
> und die Rewrites/Whitelist brechen), dann `nft`-Datei-Readback prüfen.

---

## 5. Verifikation (End-to-End)

**5G (kein Tunnel):**
```
nslookup doh.mullvad.net 127.0.0.1     # -> 194.242.2.2 (aus Rewrite, kein Lookup)
nslookup orf.at 127.0.0.1              # -> echte IPs
```

**WG-Tunnel (Hauptpfad über UCGF) — der eigentliche Test:**
```
# Tunnel verbinden, dann:
nslookup orf.at 127.0.0.1              # muss auflösen = Mullvad kommt durch VPN-Zone
timeout 6 tcpdump -ni wgclient3 'host 194.242.2.2' -c 4 &
sleep 1; nslookup heise.de 127.0.0.1 >/dev/null 2>&1; wait
# Erwartung: 192.168.8.4 -> 194.242.2.2:443 auf wgclient3, MIT Antwort (SYN-ACK)
```

**Gegenprobe (fremdes DoH muss im Tunnel tot sein):**
Upstream testweise auf `https://1.1.1.1/dns-query` → `nslookup` löst NICHT auf
(UCGF dropt 1.1.1.1 in VPN-Zone). Danach zurück auf Mullvad.

> ⚠️ Der AGH-GUI-Button „Upstreams testen" wirft bei gemischten Listen pauschal **alle** rot,
> wenn einer timeouted — nicht darauf verlassen, echter `nslookup`-Test ist maßgeblich.

---

## 6. Merksätze

- **IP-Literal-DoH = SNI-Problem.** Immer Hostname + Rewrite für die IP.
- **Rewrite braucht `enabled: true`** (AGH 0.107.78), sonst still deaktiviert.
- **VPN-Zone der UCGF hat kein `Block_DoH-App_VPN`** → nur `GRP_DoH`-IP-Filter → Anbieter außerhalb der Liste kommt durch.
- **Nie** den gewählten Mullvad-Endpunkt in `GRP_DoH` aufnehmen.
- Bootstrap ist der single point of failure im Tunnel → durch Rewrite eliminiert.
