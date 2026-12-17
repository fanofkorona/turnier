import fs from 'fs';
const d=JSON.parse(fs.readFileSync('links.json'));let kaputt=0;
for(const l of [...d.regelwerke,...d.formulare]){
  try{const r=await fetch(l.u,{signal:AbortSignal.timeout(30000),headers:{'user-agent':'Mozilla/5.0'}});l.ok=r.ok}catch{l.ok=false}
  if(!l.ok){kaputt++;console.log('Nicht erreichbar:',l.u)}
}
d.stand=new Date().toISOString().slice(0,10);
fs.writeFileSync('links.json',JSON.stringify(d,null,1));
fs.writeFileSync('linkfehler.txt',String(kaputt));
