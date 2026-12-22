import io
import zipfile

XLSX_NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
REL_NS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def _build_xlsx(shared: list, rows_xml: str) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        zf.writestr(
            "xl/sharedStrings.xml",
            '<?xml version="1.0" encoding="UTF-8"?><sst xmlns="{}">{}</sst>'.format(
                XLSX_NS, "".join("<si><t>{}</t></si>".format(s) for s in shared)
            ),
        )
        zf.writestr(
            "xl/workbook.xml",
            '<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="{}" xmlns:r="{}"><sheets>'
            '<sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>'.format(XLSX_NS, REL_NS),
        )
        zf.writestr(
            "xl/_rels/workbook.xml.rels",
            '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
            "</Relationships>",
        )
        zf.writestr(
            "xl/worksheets/sheet1.xml",
            '<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="{}"><sheetData>{}</sheetData></worksheet>'.format(
                XLSX_NS, rows_xml
            ),
        )
    return buf.getvalue()


def test_import_students_from_xlsx(client, seed, teacher_headers):
    created = client.post("/api/classes", headers=teacher_headers, json={"name": "四(12)班", "grade": "四年级"})
    assert created.status_code == 201, created.text
    class_id = created.json()["id"]
    shared = ["四（12）班花名册", "学号", "姓名", "陈戈", "皮俊辰", "王小明", "李小红"]
    rows_xml = (
        '<row r="1"><c r="A1" t="s"><v>0</v></c></row>'
        '<row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2" t="s"><v>2</v></c></row>'
        '<row r="3"><c r="A3" t="s"><v>3</v></c><c r="F3" t="s"><v>4</v></c></row>'
        '<row r="4"><c r="A4"><v>101</v></c><c r="B4" t="inlineStr"><is><t>王小明</t></is></c></row>'
        '<row r="5"><c r="A5"><v>102.0</v></c><c r="B5" t="s"><v>6</v></c><c r="C5" t="inlineStr"><is><t>男</t></is></c></row>'
    )
    data = _build_xlsx(shared, rows_xml)
    resp = client.post(
        "/api/classes/{}/students/import".format(class_id),
        headers=teacher_headers,
        files={"file": ("花名册xlsx.xlsx", io.BytesIO(data), "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")},
    )
    assert resp.status_code == 200, resp.text
    assert resp.json() == {"created": 4, "updated": 0, "total": 4}

    students = client.get("/api/classes/{}/students".format(class_id), headers=teacher_headers).json()
    pairs = sorted((s["student_no"], s["name"]) for s in students)
    assert pairs == sorted([("", "陈戈"), ("", "皮俊辰"), ("101", "王小明"), ("102", "李小红")])
    assert len(pairs) == 4
