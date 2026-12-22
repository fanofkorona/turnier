// Supabase Edge Function "benutzer": nur Admins dürfen Konten anlegen oder einladen
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type' };
const antwort = (status, body) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    const db = createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } });
    const token = (req.headers.get('Authorization') || '').replace('Bearer ', '');
    const { data: { user } } = await db.auth.getUser(token);
    if (!user) return antwort(401, { fehler: 'Nicht angemeldet.' });
    // Rolle mit den Rechten des Aufrufers lesen
    const alsNutzer = createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_ANON_KEY'), { global: { headers: { Authorization: 'Bearer ' + token } }, auth: { persistSession: false } });
    const { data: rolle } = await alsNutzer.rpc('rolle_ich');
    if (rolle !== 'admin') return antwort(403, { fehler: 'Nur für Admins.' });

    const { art, email, vorname, nachname, passwort, neueRolle, zurueck } = await req.json();
    if (!email || !vorname || !nachname || !['teilnehmer', 'schiessleiter', 'vorstand', 'admin'].includes(neueRolle)) return antwort(400, { fehler: 'Angaben unvollständig.' });
    const daten = { vorname, nachname };
    let ergebnis;
    if (art === 'einladen') ergebnis = await db.auth.admin.inviteUserByEmail(email, { data: daten, redirectTo: zurueck });
    else {
      if (!passwort || passwort.length < 12) return antwort(400, { fehler: 'Passwort braucht mindestens 12 Zeichen.' });
      ergebnis = await db.auth.admin.createUser({ email, password: passwort, email_confirm: true, user_metadata: daten });
    }
    if (ergebnis.error) return antwort(400, { fehler: ergebnis.error.message });
    if (neueRolle !== 'teilnehmer') {
      // Rolle über die Admin-Funktion der Datenbank setzen
      const { error } = await alsNutzer.rpc('setze_rolle', { u: ergebnis.data.user.id, r: neueRolle });
      if (error) return antwort(500, { fehler: 'Konto angelegt, Rolle bitte manuell setzen.' });
    }
    return antwort(200, { ok: true });
  } catch (e) {
    return antwort(500, { fehler: 'Unerwarteter Fehler.' });
  }
});
