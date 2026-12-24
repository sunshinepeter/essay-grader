import csv
import os
import threading
from typing import Any, Dict, List

_PDF_LOCK = threading.Lock()

SEVERITY_LABEL = {"error": "错误", "warning": "警告", "suggestion": "建议"}


_FONT_CANDIDATES = (
    "/System/Library/Fonts/Supplemental/Songti.ttc",
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/System/Library/Fonts/STHeiti Light.ttc",
    "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc",
    "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
    "C:/Windows/Fonts/simhei.ttf",
)


def _font_candidates() -> List[str]:
    from ..config import settings

    out: List[str] = []
    if settings.pdf_font_path:
        out.append(settings.pdf_font_path)
    out.extend(_FONT_CANDIDATES)
    return [p for p in out if os.path.exists(p)]


def _new_pdf():
    from fpdf import FPDF

    pdf = FPDF()
    pdf.set_auto_page_break(auto=True, margin=16)
    pdf.add_page()
    added = False
    for path in _font_candidates():
        try:
            pdf.add_font("cjk", "", path)
            pdf.set_font("cjk", size=11)
            added = True
            break
        except Exception:
            continue
    if not added:  # pragma: no cover - fallback loses CJK glyphs but never crashes
        pdf.set_font("Helvetica", size=11)
    return pdf


def _safe_text(value: Any) -> str:
    return str(value if value is not None else "").replace("\r\n", "\n").strip()


def _normalize_essay_text(raw: Any) -> str:
    unified = _safe_text(raw).replace("\r", "\n")
    paragraphs: List[str] = []
    current = ""
    for raw_line in unified.split("\n"):
        line = raw_line.strip()
        if not line:
            if current:
                paragraphs.append(current)
                current = ""
            continue
        if not current:
            current = line
        else:
            l, r = current[-1], line[0]
            if l.isascii() and r.isascii() and l.isalnum() and r.isalnum():
                current += " " + line
            else:
                current += line
    if current:
        paragraphs.append(current)
    return "\n".join(paragraphs)


def _draw_wrapped_row(
    pdf,
    widths: List[float],
    values: List[Any],
    aligns: List[str],
    line_height: float = 5.0,
    padding: float = 1.2,
) -> None:
    texts = [_safe_text(v) for v in values]
    heights: List[float] = []
    for width, text in zip(widths, texts):
        measured = pdf.multi_cell(
            width,
            line_height,
            text,
            border=0,
            align="L",
            dry_run=True,
            output="HEIGHT",
            wrapmode="CHAR",
            padding=padding,
        )
        heights.append(float(measured))
    row_height = max(heights)
    if pdf.get_y() + row_height > pdf.page_break_trigger:
        pdf.add_page()
    x0 = pdf.l_margin
    y0 = pdf.get_y()
    x = x0
    for width, text, align in zip(widths, texts, aligns):
        pdf.rect(x, y0, width, row_height)
        pdf.set_xy(x, y0)
        pdf.multi_cell(
            width,
            line_height,
            text,
            border=0,
            align=align,
            new_x="LEFT",
            new_y="TOP",
            wrapmode="CHAR",
            padding=padding,
        )
        x += width
    pdf.set_xy(x0, y0 + row_height)


def render_pdf_report(data: Dict[str, Any], output_path: str) -> None:
    """Render a single essay correction report.

    `data` keys: school_name, task_title, student_name, student_no, reviewed,
    text, annotations (list of dict), dimensions (list of {key,name,score,max,comment}),
    total_score, total_max, summary, strengths, improvements, next_steps.
    """
    with _PDF_LOCK:
        pdf = _new_pdf()
        w = pdf.w - pdf.l_margin - pdf.r_margin

        pdf.set_font_size(16)
        pdf.cell(w, 10, _safe_text("作文批改报告"), new_x="LMARGIN", new_y="NEXT", align="C")
        pdf.set_font_size(9)
        meta = "{} ｜ 学生：{}（{}） ｜ 题目：{}".format(
            _safe_text(data.get("school_name")),
            _safe_text(data.get("student_name")),
            _safe_text(data.get("student_no")),
            _safe_text(data.get("task_title")),
        )
        pdf.multi_cell(w, 5, _safe_text(meta), new_x="LMARGIN", new_y="NEXT")
        status_note = "教师已复核" if data.get("reviewed") else "AI 初评，待教师复核"
        pdf.multi_cell(
            w,
            5,
            _safe_text("批改状态：{} ｜ AI 仅提供初评建议，最终评分以教师确认为准".format(status_note)),
            new_x="LMARGIN",
            new_y="NEXT",
        )
        pdf.ln(2)

        # Score table
        pdf.set_font_size(11)
        pdf.cell(w, 7, _safe_text("一、评分"), new_x="LMARGIN", new_y="NEXT")
        pdf.set_font_size(9)
        col_w = [w * 0.22, w * 0.12, w * 0.66]
        _draw_wrapped_row(pdf, col_w, ["维度", "得分", "评分理由"], ["L", "C", "L"])
        for dim in data.get("dimensions", []):
            _draw_wrapped_row(
                pdf,
                col_w,
                [
                    dim.get("name"),
                    "{} / {}".format(dim.get("score"), dim.get("max")),
                    dim.get("comment"),
                ],
                ["L", "C", "L"],
            )
        pdf.set_font_size(10)
        pdf.cell(
            w,
            7,
            _safe_text("总分：{} / {}".format(data.get("total_score"), data.get("total_max"))),
            new_x="LMARGIN",
            new_y="NEXT",
        )
        pdf.ln(2)

        # Summary
        pdf.set_font_size(11)
        pdf.cell(w, 7, _safe_text("二、总评"), new_x="LMARGIN", new_y="NEXT")
        pdf.set_font_size(9)
        pdf.multi_cell(w, 5.5, _safe_text(data.get("summary") or "（无）"), new_x="LMARGIN", new_y="NEXT")
        pdf.ln(1)

        strengths = data.get("strengths") or []
        improvements = data.get("improvements") or []
        next_steps = data.get("next_steps") or ""
        pdf.set_font_size(11)
        pdf.cell(w, 7, _safe_text("三、亮点与改进"), new_x="LMARGIN", new_y="NEXT")
        pdf.set_font_size(9)
        pdf.multi_cell(
            w,
            5.5,
            _safe_text(
                "亮点：\n{}\n\n改进方向：\n{}\n\n下一步建议：\n{}".format(
                    "\n".join("- {}".format(_safe_text(s)) for s in strengths) or "（无）",
                    "\n".join("- {}".format(_safe_text(s)) for s in improvements) or "（无）",
                    _safe_text(next_steps) or "（无）",
                )
            ),
            new_x="LMARGIN",
            new_y="NEXT",
        )
        pdf.ln(1)

        # Annotations
        annotations = [a for a in data.get("annotations", []) if a.get("status") != "rejected"]
        pdf.set_font_size(11)
        pdf.cell(w, 7, _safe_text("四、逐句批注（{} 条）".format(len(annotations))), new_x="LMARGIN", new_y="NEXT")
        pdf.set_font_size(9)
        if not annotations:
            pdf.multi_cell(w, 5.5, _safe_text("（无批注）"), new_x="LMARGIN", new_y="NEXT")
        for i, a in enumerate(annotations, start=1):
            sev = SEVERITY_LABEL.get(a.get("severity", ""), a.get("severity", ""))
            source = "教师" if a.get("source") == "teacher" else "AI"
            lines = [
                "{}. [{} | {} | {}] 原句：{}".format(i, _safe_text(a.get("type")), sev, source, _safe_text(a.get("quote"))),
                "    问题：{}".format(_safe_text(a.get("problem"))),
                "    建议：{}".format(_safe_text(a.get("suggestion"))),
            ]
            if a.get("revised"):
                lines.append("    修改示例：{}".format(_safe_text(a.get("revised"))))
            pdf.multi_cell(w, 5.2, _safe_text("\n".join(lines)), new_x="LMARGIN", new_y="NEXT")
            pdf.ln(1)
        pdf.ln(1)

        # Original text
        pdf.set_font_size(11)
        pdf.cell(w, 7, _safe_text("五、作文原文"), new_x="LMARGIN", new_y="NEXT")
        pdf.set_font_size(9)
        pdf.multi_cell(
            w,
            5.5,
            _safe_text(_normalize_essay_text(data.get("text"))),
            new_x="LMARGIN",
            new_y="NEXT",
        )

        pdf.output(output_path)


def render_task_csv(rows: List[Dict[str, Any]], headers: List[str], output_path: str) -> None:
    with open(output_path, "w", newline="", encoding="utf-8-sig") as f:
        writer = csv.DictWriter(f, fieldnames=headers, extrasaction="ignore")
        writer.writeheader()
        for row in rows:
            writer.writerow(row)
