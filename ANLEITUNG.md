# Wettkampfportal, Version 14 (vollständig)

## A. Update einer bestehenden Installation (ab Version 13)
1. Supabase > SQL Editor: Inhalt von `update-v14.sql` einfügen und ausführen. Davor müssen alle früheren Updates bis `update-v13.sql` gelaufen sein.
2. GitHub: alle Dateien aus diesem Ordner **außer dem Ordner `nur-bei-neuinstallation`** hochladen (Add file > Upload files). Dabei werden `index.html`, `pdf.js` und die übrigen Programmdateien ersetzt. Die Datei `.github/workflows/linkcheck.yml` bleibt unverändert.
3. Seite mit Strg+F5 neu laden.

Deine Dateien `config.js`, `datenschutz.html` und `links.json` bleiben unverändert und werden nicht überschrieben.

## B. Neuinstallation
1. **Supabase** (supabase.com): neues Projekt, Region Frankfurt. SQL Editor: kompletten Inhalt von `schema.sql` einmal ausführen.
2. Authentication: E-Mail-Bestätigung an, Passwort-Mindestlänge 12, eigener E-Mail-Versand (SMTP), Site URL und Redirect URL auf die GitHub-Pages-Adresse setzen.
3. Edge Functions: neue Funktion `benutzer` im Editor anlegen, Inhalt von `benutzer-funktion.ts` einfügen, „Verify JWT“ ausschalten, Deploy.
4. **GitHub**: neues öffentliches Repository, alle Dateien hochladen (auch die aus `nur-bei-neuinstallation`, dort zuerst `config.js` ausfüllen). Die Datei `.github/workflows/linkcheck.yml` über „Create new file“ mit dem vollständigen Pfad anlegen. Settings > Pages: Branch `main`, Ordner `/ (root)`.
5. Seite öffnen, registrieren, Link in der E-Mail bestätigen. Dann im SQL Editor: `update profile set rolle='admin' where email='deine@mail.de';`
6. Als Admin unter Verwaltung Verein und Landesverband eintragen, Wettkampf, Disziplinen und Zeitfenster anlegen.
7. `datenschutz.html` ausfüllen, Verträge zur Auftragsverarbeitung abschließen.

## Hinweise
- Der Katalog enthält nur einen geprüften Grundbestand an BDS-Disziplinen. Weitere BDS- und DSB-Disziplinen importierst du unter Verwaltung > Katalog importieren.
- `links.json` enthält Links des BDS Landesverbands 4. Andere Verbände ersetzen sie durch eigene Links.
- Sportjahr = Kalenderjahr. Anmeldungen, die vor Update 14 entstanden sind, zählen im Widget „Anmeldungen bis Fristende“ mit dem Tag des Updates.
