# Einrichtung (alles im Browser)

## A. Datenbank (supabase.com)
1. Kostenloses Konto und neues Projekt anlegen, Region Frankfurt.
2. SQL Editor: kompletten Inhalt von `schema.sql` einfügen, **Run** (nur einmal, in einem leeren Projekt).
3. Authentication: E-Mail-Bestätigung an, Passwort-Mindestlänge 12.
4. Authentication > SMTP: eigenen E-Mail-Versand eintragen (Postfach oder Maildienst des Vereins).
5. Project Settings > API Keys: Projekt-URL und **anon**-Key kopieren. Niemals den service_role- oder Secret-Key.

## B. Webseite (github.com)
1. **New repository**, Name z. B. `turnier`, Public.
2. **Add file > Upload files**: `index.html`, `datenschutz.html`, `supabase.js`, `config.js`, `schema.sql`, `ANLEITUNG.md` hochladen, Commit.
3. `config.js` öffnen (Stift-Symbol), URL und Key eintragen, Commit.
4. **Settings > Pages**: Deploy from a branch, `main`, `/ (root)`, Save.
5. Die angezeigte Adresse (`https://NAME.github.io/turnier/`) in Supabase unter Authentication > URL Configuration als Site URL und Redirect URL eintragen.

## C. Erster Start
1. Seite öffnen, registrieren, Link in der E-Mail bestätigen.
2. Supabase SQL Editor: `update profile set rolle='admin' where email='deine@mail.de';`
3. Seite neu laden. Unter Verwaltung Turnier, Disziplinen und Zeitfenster anlegen.

## Update von Version 4
Nur `update-v5.sql` im SQL Editor ausführen und `index.html` in GitHub ersetzen. `config.js` behalten.

## Update von Version 5
`update-v6.sql` ausführen; `index.html`, `supabase.js`, `datenschutz.html` hochladen. `config.js` behalten.

## DSGVO vor dem Start
- `datenschutz.html` ausfüllen und prüfen lassen, Impressum prüfen.
- Auftragsverarbeitungsvertrag (DPA) mit Supabase und dem Mailanbieter abschließen; Verzeichnis der Verarbeitungstätigkeiten ergänzen.
- Löschfrist festlegen. Zwei-Faktor-Anmeldung für die Supabase- und GitHub-Konten aktivieren.

## Betrieb
- Kostenlose Supabase-Projekte pausieren nach längerer Inaktivität. Vor jedem Turnier im Dashboard prüfen.
- Turnierplan regelmäßig als CSV sichern, Datenschutzerklärung veröffentlichen.
