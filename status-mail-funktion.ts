// Supabase Edge Function "status-mail": schickt eine Status-E-Mail bei Benutzeranlage, -änderung und -löschung
// Versand per SMTP über das vorhandene Postfach (GMX). Supabase sperrt die Ports 25 und 587, deshalb Port 465 (SSL).
import nodemailer from 'npm:nodemailer@6.9.16';
const FELDER: Record<string, string> = {
  vorname: 'Vorname', nachname: 'Nachname', email: 'E-Mail-Adresse', rolle: 'Rolle',
  anonym: 'Name in Ranglisten verbergen', passwort_geaendert: 'Passwort geändert', email_bestaetigt: 'E-Mail bestätigt',
};
const zeit = (d = new Date()) => d.toLocaleString('de-DE', { timeZone: 'Europe/Berlin', dateStyle: 'medium', timeStyle: 'medium' });
const gleich = (a: string, b: string) => a.length === b.length && [...a].reduce((x, c, i) => x | (c.charCodeAt(0) ^ b.charCodeAt(i)), 0) === 0;

Deno.serve(async (req) => {
  const geheim = Deno.env.get('WEBHOOK_SECRET') ?? '';
  if (!geheim || !gleich(req.headers.get('x-webhook-secret') ?? '', geheim)) return new Response('Zugriff verweigert', { status: 403 });
  try {
    const { art, record, old_record } = await req.json();
    const r = record ?? old_record ?? {};
    const name = `${r.vorname ?? ''} ${r.nachname ?? ''}`.trim() || '(ohne Namen)';
    const zeilen: string[] = [];
    let titel = '';
    if (art === 'INSERT') titel = 'Benutzer angelegt';
    else if (art === 'DELETE') titel = 'Benutzer gelöscht';
    else {
      titel = 'Benutzer geändert';
      for (const k of Object.keys(FELDER)) {
        if (record[k] !== old_record[k]) {
          const fmt = (v: unknown) => v == null || v === '' ? '(leer)' : /_(geaendert|bestaetigt)$/.test(k) ? zeit(new Date(String(v))) : String(v);
          zeilen.push(k.startsWith('passwort') || k === 'email_bestaetigt' ? `${FELDER[k]}: ${fmt(record[k])}` : `${FELDER[k]}: ${fmt(old_record[k])} -> ${fmt(record[k])}`);
        }
      }
      if (!zeilen.length) return new Response('keine relevante Änderung', { status: 200 });
    }
    const text = [
      `Ereignis: ${titel}`,
      `Zeitpunkt: ${zeit()}`,
      `Benutzer: ${name}`,
      `E-Mail: ${r.email ?? '-'}`,
      `Rolle: ${r.rolle ?? '-'}`,
      `Benutzer-ID: ${r.id ?? '-'}`,
      ...(zeilen.length ? ['', 'Änderungen:', ...zeilen.map((z) => '- ' + z)] : []),
      '', 'Automatische Status-Meldung aus der Entwicklungsphase des Wettkampfportals. Passwörter werden nie übermittelt.',
    ].join('\n');
    const benutzer = Deno.env.get('SMTP_USER'), passwort = Deno.env.get('SMTP_PASS');
    if (!benutzer || !passwort) { console.error('SMTP_USER oder SMTP_PASS fehlt'); return new Response('nicht konfiguriert', { status: 500 }); }
    const transport = nodemailer.createTransport({
      host: Deno.env.get('SMTP_HOST') ?? 'mail.gmx.net', port: Number(Deno.env.get('SMTP_PORT') ?? 465), secure: true,
      auth: { user: benutzer, pass: passwort }, connectionTimeout: 10000, greetingTimeout: 10000, socketTimeout: 15000,
    });
    try {
      await transport.sendMail({
        from: `Wettkampfportal <${Deno.env.get('MAIL_VON') ?? benutzer}>`,
        to: Deno.env.get('MAIL_AN') ?? 'rene.just@gmx.net',
        subject: `[Wettkampfportal] ${titel}: ${name} (${r.email ?? 'ohne E-Mail'})`,
        text,
      });
    } catch (e) { console.error('SMTP-Fehler', String(e)); return new Response('Versand fehlgeschlagen', { status: 502 }); }
    return new Response('gesendet', { status: 200 });
  } catch (e) {
    console.error('status-mail', e);
    return new Response('Fehler', { status: 500 });
  }
});
