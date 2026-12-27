"""Optional. Bundle the synthetic release samples from collect-batch2.sh. Requires pypdf."""
import sys
from io import BytesIO
from pathlib import Path
from pypdf import PdfReader, PdfWriter

titles = [
    "排期板", "顺场表", "分景表", "拍摄计划", "机位灯光图", "创作稿", "分镜表", "故事板",
    "通告单", "换日后重导-V1", "DAY02-V1", "DAY02-V2",
]


def bundle(folder):
    writer = PdfWriter()
    writer.add_metadata({"/Title": "数字人下班以后 · 制片样张", "/Author": "F102"})
    originals, offsets = [], []
    for title in titles:
        reader = PdfReader(folder / "样张" / (title + ".pdf"))
        if not reader.pages:
            raise ValueError(f"没有可读内容 · {title}")
        offsets.append(len(originals))
        originals.extend(reader.pages)
        writer.append(reader, outline_item=title, import_outline=False)

    data = BytesIO()
    writer.write(data)
    check = PdfReader(data)
    if ([item.title for item in check.outline] != titles
            or [check.get_destination_page_number(item) for item in check.outline] != offsets
            or len(check.pages) != len(originals)):
        raise ValueError("书签或页码有误")
    for index, (a, b) in enumerate(zip(originals, check.pages), 1):
        if (a.mediabox != b.mediabox or abs(float(b.mediabox.width) - 595.28) > 1
                or abs(float(b.mediabox.height) - 841.89) > 1
                or a.get_contents().get_data() != b.get_contents().get_data()):
            raise ValueError(f"合订本与原件不符 · 第 {index} 页")
    with (folder / "制片样张合订本.pdf").open("xb") as output:
        output.write(data.getvalue())
    print(f"已核对 {len(titles)} 个书签、{len(originals)} 页的绘制内容及尺寸。")


if __name__ == "__main__":
    bundle(Path(sys.argv[1]))
