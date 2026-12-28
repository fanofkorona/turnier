// Supabase Edge Function "status-mail"
// Schickt Status-E-Mails (Benutzer angelegt, geändert, gelöscht) und Meldungen über Rollen-Anfragen.
// Versand per SMTP über ein vorhandenes Postfach (GMX). Supabase sperrt die Ports 25 und 587, deshalb Port 465 (SSL).
import nodemailer from 'npm:nodemailer@6.9.16';

const FELDER: Record<string, string> = {
  vorname: 'Vorname', nachname: 'Nachname', email: 'E-Mail-Adresse', rollen: 'Rollen',
  anonym: 'Name in Ranglisten verbergen', passwort_geaendert: 'Passwort geändert', email_bestaetigt: 'E-Mail bestätigt',
};
const ROLLEN: Record<string, string> = { teilnehmer: 'Teilnehmer', schiessleiter: 'Schießleiter', vorstand: 'Vorstand', admin: 'Admin' };
const zeit = (d = new Date()) => d.toLocaleString('de-DE', { timeZone: 'Europe/Berlin', dateStyle: 'medium', timeStyle: 'medium' });
const gleich = (a: string, b: string) => a.length === b.length && [...a].reduce((x, c, i) => x | (c.charCodeAt(0) ^ b.charCodeAt(i)), 0) === 0;
const rollenListe = (v: unknown, fallback?: unknown) => (Array.isArray(v) ? v : fallback ? [fallback] : []).map((x) => ROLLEN[String(x)] ?? String(x)).join(', ') || '-';
const gueltig = (s: unknown) => typeof s === 'string' && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(s);

Deno.serve(async (req) => {
  const geheim = Deno.env.get('WEBHOOK_SECRET') ?? '';
  if (!geheim || !gleich(req.headers.get('x-webhook-secret') ?? '', geheim)) return new Response('Zugriff verweigert', { status: 403 });
  try {
    const { art, record, old_record, anfrage, benutzer, empfaenger } = await req.json();
    const standardAn = Deno.env.get('MAIL_AN') ?? 'rene.just@gmx.net';
    let an: string[] = [standardAn];
    let titel = '';
    let betreff = '';
    let text = '';

    if (art === 'ANFRAGE') {
      // Rollen-Anfrage: Mail an alle Admins mit E-Mail-Adresse, sonst an die Standardadresse
      const b = benutzer ?? {};
      const name = `${b.vorname ?? ''} ${b.nachname ?? ''}`.trim() || '(ohne Namen)';
      const gewuenscht = ROLLEN[anfrage?.gewuenscht] ?? String(anfrage?.gewuenscht);
      an = Array.isArray(empfaenger) ? empfaenger.filter(gueltig) : [];
      if (!an.length) an = [standardAn];
      betreff = `[Wettkampfportal] Rollen-Anfrage: ${name} möchte ${gewuenscht} werden`;
      text = [
        `${name} bittet um die Rolle „${gewuenscht}“.`,
        '',
        `Zeitpunkt: ${zeit()}`,
        `Benutzer: ${name}`,
        `E-Mail: ${b.email ?? '-'}`,
        `Aktuelle Rollen: ${rollenListe(b.rollen, b.rolle)}`,
        `Gewünschte Rolle: ${gewuenscht}`,
        `Begründung: ${anfrage?.grund ?? '(keine)'}`,
        '',
        `Bearbeiten: im Portal unter „Benutzer“ > „Rollen-Anfragen“ genehmigen oder ablehnen.${Deno.env.get('PORTAL_URL') ? '\nPortal: ' + Deno.env.get('PORTAL_URL') : ''}`,
        'Der Teilnehmer wird nach deiner Entscheidung im Dashboard informiert.',
      ].join('\n');
    } else {
      const r = record ?? old_record ?? {};
      const name = `${r.vorname ?? ''} ${r.nachname ?? ''}`.trim() || '(ohne Namen)';
      const zeilen: string[] = [];
      if (art === 'INSERT') titel = 'Benutzer angelegt';
      else if (art === 'DELETE') titel = 'Benutzer gelöscht';
      else {
        titel = 'Benutzer geändert';
        for (const k of Object.keys(FELDER)) {
          if (JSON.stringify(record[k]) !== JSON.stringify(old_record[k])) {
            const fmt = (v: unknown) => Array.isArray(v) ? rollenListe(v) : v == null || v === '' ? '(leer)' : /_(geaendert|bestaetigt)$/.test(k) ? zeit(new Date(String(v))) : String(v);
            zeilen.push(k.startsWith('passwort') || k === 'email_bestaetigt' ? `${FELDER[k]}: ${fmt(record[k])}` : `${FELDER[k]}: ${fmt(old_record[k])} -> ${fmt(record[k])}`);
          }
        }
        if (!zeilen.length) return new Response('keine relevante Änderung', { status: 200 });
      }
      betreff = `[Wettkampfportal] ${titel}: ${name} (${r.email ?? 'ohne E-Mail'})`;
      text = [
        `Ereignis: ${titel}`, `Zeitpunkt: ${zeit()}`, `Benutzer: ${name}`, `E-Mail: ${r.email ?? '-'}`,
        `Rollen: ${rollenListe(r.rollen, r.rolle)}`, `Benutzer-ID: ${r.id ?? '-'}`,
        ...(zeilen.length ? ['', 'Änderungen:', ...zeilen.map((z) => '- ' + z)] : []),
        '', 'Automatische Status-Meldung aus der Entwicklungsphase des Wettkampfportals. Passwörter werden nie übermittelt.',
      ].join('\n');
    }

    const benutzername = Deno.env.get('SMTP_USER'), passwort = Deno.env.get('SMTP_PASS');
    if (!benutzername || !passwort) { console.error('SMTP_USER oder SMTP_PASS fehlt'); return new Response('nicht konfiguriert', { status: 500 }); }
    const transport = nodemailer.createTransport({
      host: Deno.env.get('SMTP_HOST') ?? 'mail.gmx.net', port: Number(Deno.env.get('SMTP_PORT') ?? 465), secure: true,
      auth: { user: benutzername, pass: passwort }, connectionTimeout: 10000, greetingTimeout: 10000, socketTimeout: 15000,
    });
    try {
      await transport.sendMail({ from: `Wettkampfportal <${Deno.env.get('MAIL_VON') ?? benutzername}>`, to: an, subject: betreff, text });
    } catch (e) { console.error('SMTP-Fehler', String(e)); return new Response('Versand fehlgeschlagen', { status: 502 }); }
    return new Response('gesendet', { status: 200 });
  } catch (e) {
    console.error('status-mail', e);
    return new Response('Fehler', { status: 500 });
  }
});
