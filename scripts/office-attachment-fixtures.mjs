import { execFileSync } from 'node:child_process';

export const previewText = 'Office attachment preview';
export const wordPageTwoText = 'After the Word page break';
export const wordFlowEndText = 'End of the flowing Word document';

function officeFile(main, mime, parts, related = []) {
  const contentTypes = [
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>',
    '<Default Extension="xml" ContentType="application/xml"/>',
    ...[[main, mime], ...related].map(([name, type]) => `<Override PartName="/${name}" ContentType="application/vnd.openxmlformats-officedocument.${type}+xml"/>`),
  ];
  const entries = {
    '[Content_Types].xml': `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">${contentTypes.join('')}</Types>`,
    '_rels/.rels': relationships([['officeDocument', main]]),
    ...parts,
  };
  return execFileSync('python3', ['-c', `
import io, json, sys, zipfile
out = io.BytesIO()
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as archive:
    for name, content in json.load(sys.stdin).items():
        archive.writestr(name, content.encode('utf-8'))
sys.stdout.buffer.write(out.getvalue())
`], { input: JSON.stringify(entries) });
}

const schema = 'http://schemas.openxmlformats.org';
const relationship = `${schema}/officeDocument/2006/relationships`;
function relationships(entries) {
  return `<Relationships xmlns="${schema}/package/2006/relationships">${entries.map(([type, target], index) =>
    `<Relationship Id="rId${index + 1}" Type="${relationship}/${type}" Target="${target}"/>`).join('')}</Relationships>`;
}

export function wordFixture({ flow = false } = {}) {
  const paragraph = text => `<w:p><w:r><w:t>${text}</w:t></w:r></w:p>`;
  const content = flow
    ? Array.from({ length: 90 }, (_, index) => paragraph(`Flowing paragraph ${index + 1}.`)).join('') + paragraph(wordFlowEndText)
    : `<w:p><w:r><w:t>${previewText} &lt;img src=x&gt;</w:t><w:br w:type="page"/></w:r></w:p>${paragraph(wordPageTwoText)}`;
  return officeFile('word/document.xml', 'wordprocessingml.document.main', {
    'word/document.xml': `<w:document xmlns:w="${schema}/wordprocessingml/2006/main"><w:body>${content}<w:sectPr><w:pgSz w:w="12240" w:h="15840"/></w:sectPr></w:body></w:document>`,
  });
}

export function excelFixture() {
  return officeFile('xl/workbook.xml', 'spreadsheetml.sheet.main', {
    'xl/workbook.xml': `<workbook xmlns="${schema}/spreadsheetml/2006/main" xmlns:r="${relationship}"><sheets><sheet name="Budget" sheetId="1" r:id="rId1"/><sheet name="Forecast" sheetId="2" r:id="rId2"/></sheets></workbook>`,
    'xl/_rels/workbook.xml.rels': relationships([['worksheet', 'worksheets/sheet1.xml'], ['worksheet', 'worksheets/sheet2.xml']]),
    'xl/worksheets/sheet1.xml': `<worksheet xmlns="${schema}/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>${previewText}</t></is></c><c r="B1"><v>42</v></c></row></sheetData></worksheet>`,
    'xl/worksheets/sheet2.xml': `<worksheet xmlns="${schema}/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Second worksheet</t></is></c></row></sheetData></worksheet>`,
  }, [['xl/worksheets/sheet1.xml', 'spreadsheetml.worksheet'], ['xl/worksheets/sheet2.xml', 'spreadsheetml.worksheet']]);
}

export function powerpointFixture(titles = [previewText, 'Second slide']) {
  const xmlns = `xmlns:p="${schema}/presentationml/2006/main" xmlns:a="${schema}/drawingml/2006/main" xmlns:r="${relationship}"`;
  const slide = text => `<p:sld ${xmlns}><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:sp><p:nvSpPr><p:cNvPr id="2" name="Title"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="914400" y="457200"/><a:ext cx="6400800" cy="1371600"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="CDE4F5"/></a:solidFill></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr sz="2400"><a:latin typeface="Calibri"/></a:rPr><a:t>${text}</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>`;
  const paths = titles.map((_, index) => `slides/slide${index + 1}.xml`);
  const ids = paths.map((_, index) => `<p:sldId id="${256 + index}" r:id="rId${index + 1}"/>`);
  return officeFile('ppt/presentation.xml', 'presentationml.presentation.main', {
    'ppt/presentation.xml': `<p:presentation ${xmlns}><p:sldIdLst>${ids.join('')}</p:sldIdLst><p:sldSz cx="9144000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>`,
    'ppt/_rels/presentation.xml.rels': relationships(paths.map(path => ['slide', path])),
    ...Object.fromEntries(paths.map((path, index) => [`ppt/${path}`, slide(titles[index])])),
  }, paths.map(path => [`ppt/${path}`, 'presentationml.slide']));
}
