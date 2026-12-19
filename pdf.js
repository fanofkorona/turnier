// Erzeugt die Ergebnisliste als PDF (Browser und Test)
(function (root) {
  const TEAL = [16, 110, 104], MINT = [47, 185, 169], DUNKEL = [24, 40, 52], GRAU = [95, 110, 120], HELL = [236, 246, 245];
  const KLASSEN = ['Jugendklasse', 'Damenklasse 1', 'Damenklasse 2', 'Schützenklasse', 'Altersklasse', 'Seniorenklasse', 'Superseniorenklasse', 'Ohne Klasse'];
  const zahl = n => n == null ? '' : Number(n).toLocaleString('de-DE');
  const nat = (a, b) => a.localeCompare(b, 'de', { numeric: true });

  function zielscheibe(doc, x, y, r) {
    [[1, [240, 244, 245]], [.82, [30, 41, 50]], [.64, [240, 244, 245]], [.46, [30, 41, 50]], [.28, [240, 244, 245]]].forEach(([k, c]) => {
      doc.setFillColor(...c); doc.setDrawColor(120, 135, 145); doc.setLineWidth(.2); doc.circle(x, y, r * k, 'FD');
    });
    doc.setFillColor(...MINT); doc.circle(x, y, r * .12, 'F');
    doc.setDrawColor(...MINT); doc.setLineWidth(.5);
    doc.line(x - r * 1.2, y, x - r * .35, y); doc.line(x + r * .35, y, x + r * 1.2, y);
    doc.line(x, y - r * 1.2, x, y - r * .35); doc.line(x, y + r * .35, x, y + r * 1.2);
  }

  function erzeuge(jsPDF, titel, zeilen) {
    const doc = new jsPDF({ unit: 'mm', format: 'a4' }), R = 14, seitenhoehe = 297;
    const stand = new Date().toLocaleString('de-DE', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Berlin' });
    // Kopfband
    doc.setFillColor(...DUNKEL); doc.rect(0, 0, 210, 28, 'F');
    doc.setFillColor(...MINT); doc.rect(0, 28, 210, 1.6, 'F');
    zielscheibe(doc, 22, 14, 8);
    doc.setTextColor(226, 236, 241); doc.setFont('helvetica', 'bold'); doc.setFontSize(19); doc.text('Ergebnisliste', 36, 13);
    doc.setFont('helvetica', 'normal'); doc.setFontSize(11); doc.text(String(titel), 36, 21);
    doc.setFontSize(8.5); doc.text('Stand: ' + stand + ' Uhr', 196, 21, { align: 'right' });

    let y = 38;
    const dis = [...new Set(zeilen.map(z => z.disziplin))].sort(nat);
    if (!dis.length) { doc.setTextColor(...GRAU); doc.setFontSize(11); doc.text('Noch keine Ergebnisse vorhanden.', R, y); }
    for (const d of dis) {
      const dz = zeilen.filter(z => z.disziplin === d), k0 = dz[0];
      const name = k0.verband === 'Individuell' ? k0.dname : d + ' – ' + k0.dname;
      if (y > 250) { doc.addPage(); y = 20; }
      doc.setFont('helvetica', 'bold'); doc.setFontSize(12.5); doc.setTextColor(...TEAL); doc.text(name, R, y);
      doc.setDrawColor(...MINT); doc.setLineWidth(.5); doc.line(R, y + 1.8, 210 - R, y + 1.8); y += 8;
      const klassen = [...new Set(dz.map(z => z.klasse))].sort((a, b) => KLASSEN.indexOf(a) - KLASSEN.indexOf(b));
      for (const kl of klassen) {
        if (y > 262) { doc.addPage(); y = 20; }
        doc.setFont('helvetica', 'bold'); doc.setFontSize(9.5); doc.setTextColor(...GRAU); doc.text(kl, R, y);
        const rows = dz.filter(z => z.klasse === kl).sort((a, b) => (a.platz ?? 1e9) - (b.platz ?? 1e9));
        doc.autoTable({
          startY: y + 1.5, margin: { left: R, right: R, top: 20, bottom: 16 }, theme: 'plain',
          head: [['Platz', 'Name', 'Verein', 'Ergebnis', '10er', 'i-10er']],
          body: rows.map(z => [z.platz ?? '–', (z.nachname + (z.vorname ? ', ' + z.vorname : '')), z.verein || '', z.vermerk || zahl(z.punkte), zahl(z.zehner), zahl(z.innenzehner)]),
          styles: { fontSize: 9, cellPadding: 1.7, textColor: [30, 45, 55], lineColor: [210, 225, 226], lineWidth: { bottom: .2 } },
          headStyles: { fillColor: DUNKEL, textColor: [226, 236, 241], fontStyle: 'bold' },
          alternateRowStyles: { fillColor: HELL },
          columnStyles: { 0: { halign: 'center', cellWidth: 14 }, 1: { cellWidth: 52 }, 3: { halign: 'right', cellWidth: 24 }, 4: { halign: 'right', cellWidth: 16 }, 5: { halign: 'right', cellWidth: 16 } },
          didParseCell: h => { if (h.section === 'body' && h.column.index === 0 && Number(h.cell.raw) >= 1 && Number(h.cell.raw) <= 3) { h.cell.styles.fontStyle = 'bold'; h.cell.styles.textColor = TEAL; } },
        });
        y = doc.lastAutoTable.finalY + 7;
      }
      y += 2;
    }
    const n = doc.getNumberOfPages();
    for (let p = 1; p <= n; p++) {
      doc.setPage(p); doc.setFont('helvetica', 'normal'); doc.setFontSize(8); doc.setTextColor(...GRAU);
      doc.text('Seite ' + p + ' von ' + n + ' | ' + stand + ' Uhr', R, seitenhoehe - 8);
      doc.text('Vereinsturniere', 210 - R, seitenhoehe - 8, { align: 'right' });
    }
    return doc;
  }
  root.ergebnisPdf = { erzeuge };
})(typeof window !== 'undefined' ? window : globalThis);
