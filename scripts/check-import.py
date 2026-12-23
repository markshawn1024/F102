"""Read only our isolated Final Cut 13.0.1 test projects after import."""
from pathlib import Path
import plistlib, sqlite3

base=Path(__file__).resolve().parents[1]/'artifacts/C/Import'
for folder, spans, duration in [
    ('Validated', ['{(3601/1),(4/1)}','{(4/1),(2/1)}','{(2/1),(3/1)}'],'{(0/1),(9/1)}'),
    ('Check-2997', ['{(18004987/5000),(1001/500)}'],'{(0/1),(1001/500)}')]:
    event=base/(folder+'.fcpbundle')/'F102 交接'
    project=next(event.glob('*/CurrentVersion.fcpevent'))
    print(project.relative_to(base))
    records={}
    orders=[]
    audio=[]
    total=False
    with sqlite3.connect(project.as_uri()+'?mode=ro',uri=True) as db:
        for uid,kind,name,data in db.execute('select c.ZIDENTIFIER,c.ZTYPE,c.ZNAME,m.ZDICTIONARYDATA from ZCOLLECTION c join ZCOLLECTIONMD m on m.ZCOLLECTION=c.Z_PK where m.ZDICTIONARYDATA is not null'):
            obj=plistlib.loads(data)['$objects']
            strings=[s for s in obj if isinstance(s,str)]
            if name=='containedItems': orders.append(strings[2:])
            if duration in strings:total=True
            if kind=='FFAnchoredCollection':
                for s in strings:
                    if s.startswith('{('):records[uid]=s
            audio.extend(s for s in strings if s.endswith(' - a1'))
    print('source clips', [link.resolve().relative_to(base.parents[1]) for link in (event/'Original Media').iterdir()])
    print('audio',audio)
    print('ordered (source start, length)',[[records[x] for x in seq] for seq in orders if all(x in records for x in seq)])
    assert any([records.get(x) for x in seq]==spans for seq in orders)
    assert total and len(audio)==len(spans)
    print('OK',duration)
