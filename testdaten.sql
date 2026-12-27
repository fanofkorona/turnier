-- Testdaten: 10 Teilnehmer OHNE Konto und ohne E-Mail-Adresse, mit Starts und Ergebnissen im Wettkampf "LW 50m KO"
-- Grundlage: zufällig gezogene Zeilen der hochgeladenen Ergebnisliste (Disziplin, Klasse, Verein, Ergebnis, 10er, i-10er).
-- Die Namen sind frei erfunden. Voraussetzung: Update 21 (2-update-konten-rollen.sql) ist eingespielt.
do $$
declare t bigint; tids bigint[];
begin
 select id into t from turniere where titel ilike '%LW 50m KO%' order by id desc limit 1;
 if t is null then raise exception 'Wettkampf "LW 50m KO" nicht gefunden. Bitte den Titel prüfen.'; end if;
 select array_agg(id order by start) into tids from termine where turnier=t;
 insert into disziplinen(nr,name,verband) values
  ('3113','Sportgewehr SL offene Visierung HL mind. 47 mm','BDS'),
  ('3117','Zielfernrohrgewehr über 7 mm / 100 m','BDS'),
  ('3118','Zielfernrohrgewehr bis 7 mm / 100 m','BDS'),
  ('3123','Zielfernrohrgewehr SL','BDS')
 on conflict (nr) do nothing;
 insert into turnier_disziplinen(turnier,disziplin) select t,nr from disziplinen where nr in ('3113','3117','3118','3123') on conflict do nothing;
 insert into profile(id,vorname,nachname,rolle,konto) values
  ('d3e70702-b744-592b-a2a0-c8a55f641b62','Hannes','Möllenhoff','teilnehmer',false),
  ('0f6575e7-3e84-54b9-b87e-a2608d58eae8','Felix','Rosenthal','teilnehmer',false),
  ('e7b48ece-e649-5342-bb27-4106c533eb01','Sebastian','Falkenrath','teilnehmer',false),
  ('6f3da152-5abd-57d0-9059-6c4384d3795a','Sebastian','Dornseifer','teilnehmer',false),
  ('8bfc418e-71f8-5f70-85e7-59c5f17ab590','Niklas','Eisenhardt','teilnehmer',false),
  ('416d35b6-f1c9-52c9-992e-bfe9a3f80d49','Svenja','Brandtner','teilnehmer',false),
  ('03d3acdf-23e8-557f-8805-3d7687611307','Niklas','Wiesinger','teilnehmer',false),
  ('6e2be6f9-e4f5-5cb0-8224-b768e135ec0d','Jonas','Pfannkuch','teilnehmer',false),
  ('f3c46e69-6161-521f-b371-22cc6b0002ef','Kilian','Zimmermann','teilnehmer',false),
  ('9f7d74ea-a1a3-5009-949f-065e84aedc04','Tobias','Auerbach','teilnehmer',false)
 on conflict (id) do nothing;
 insert into anmeldungen(turnier,nutzer,disziplin,waffe,kaliber,klasse,verein,ergebnis,zehner,innenzehner,vermerk,termin) values
  (t,'d3e70702-b744-592b-a2a0-c8a55f641b62','3117','Testgewehr','.308 Win','Altersklasse','Sportschützen Ruhrgebiet e.V.',80,2,2,null,case when tids is null then null else tids[1+(0 % array_length(tids,1))] end),
  (t,'0f6575e7-3e84-54b9-b87e-a2608d58eae8','3118','Testgewehr','.308 Win','Schützenklasse','Sportschützenclub Orion e.V.',133,8,6,null,case when tids is null then null else tids[1+(1 % array_length(tids,1))] end),
  (t,'e7b48ece-e649-5342-bb27-4106c533eb01','3123','Testgewehr','.308 Win','Seniorenklasse','Oberhausener Schießsport Verein 1987 e.V.',125,3,2,null,case when tids is null then null else tids[1+(2 % array_length(tids,1))] end),
  (t,'6f3da152-5abd-57d0-9059-6c4384d3795a','3123','Testgewehr','.308 Win','Altersklasse','Isenberg Sportschützen e.V. Hattingen',64,1,0,null,case when tids is null then null else tids[1+(3 % array_length(tids,1))] end),
  (t,'8bfc418e-71f8-5f70-85e7-59c5f17ab590','3117','Testgewehr','.308 Win','Schützenklasse','Sportschützen Ruhrgebiet e.V.',99,3,1,null,case when tids is null then null else tids[1+(4 % array_length(tids,1))] end),
  (t,'416d35b6-f1c9-52c9-992e-bfe9a3f80d49','3117','Testgewehr','.308 Win','Damenklasse 2','Sportschützen Ruhrgebiet e.V.',103,2,1,null,case when tids is null then null else tids[1+(5 % array_length(tids,1))] end),
  (t,'03d3acdf-23e8-557f-8805-3d7687611307','3113','Testgewehr','.308 Win','Schützenklasse','Sportschützen Ruhrgebiet e.V.',100,1,0,null,case when tids is null then null else tids[1+(6 % array_length(tids,1))] end),
  (t,'6e2be6f9-e4f5-5cb0-8224-b768e135ec0d','3123','Testgewehr','.308 Win','Schützenklasse','Redhawks Bochum e.V.',90,0,0,null,case when tids is null then null else tids[1+(7 % array_length(tids,1))] end),
  (t,'f3c46e69-6161-521f-b371-22cc6b0002ef','3118','Testgewehr','.308 Win','Schützenklasse','S.S.V.Altes Eisen',136,7,2,null,case when tids is null then null else tids[1+(8 % array_length(tids,1))] end),
  (t,'9f7d74ea-a1a3-5009-949f-065e84aedc04','3117','Testgewehr','.308 Win','Schützenklasse','Sportschützen Bocholt e.V.',115,2,2,null,case when tids is null then null else tids[1+(9 % array_length(tids,1))] end)
 on conflict (turnier,nutzer,disziplin) do nothing;
end $$;

-- Kontrolle:
select p.vorname||' '||p.nachname as teilnehmer,a.disziplin,a.klasse,a.ergebnis,a.zehner,a.innenzehner from anmeldungen a join profile p on p.id=a.nutzer where p.konto=false order by a.disziplin,a.klasse,a.ergebnis desc;
