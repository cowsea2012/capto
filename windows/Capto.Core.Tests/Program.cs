using Capto.Core;
using VisibilityMode = CaptureVisibility.Mode;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Buffers.Binary;
using System.IO.Compression;

if(args.Length==3&&args[0]=="--roundtrip")
{
    try { var store=new ProjectStore();store.Save(store.Load(args[1]),args[2]);Console.WriteLine("Roundtrip saved: "+args[2]);return 0; }
    catch(Exception error) {Console.Error.WriteLine(error);return 1;}
}
if(args.Length==2&&args[0]=="--generate-expanded")
{
    var doc=Sample();doc.ApplyCrop(new(100,100,800,500));doc.Rotate(3);doc.OutputWidth=750;doc.OutputHeight=1200;
    var arrow=new Annotation{Tool=ToolKind.Arrow,Points=[new(-50,-80),new(500,300)]};doc.Objects.Add(arrow);CanvasExpansion.Expand(doc,arrow);
    new ProjectStore().Save(new(doc,SyntheticPng(1200,800)),args[1]);Console.WriteLine("Windows expanded fixture generated");return 0;
}
if(args.Length>0) {Console.Error.WriteLine("Usage: --roundtrip input.capto output.capto | --generate-expanded path.capto");return 2;}

var tests=new (string,Action)[] {
    ("expanded canvas rotations scale and reversible transforms",ExpandedCanvasGeometry),
    ("outside arrow preview threshold and ink bounds",ExpandedCanvasPreview),
    ("expanded canvas clipping and malformed JSON rejection",ExpandedCanvasClip),
    ("expanded canvas single history transaction and atomic limits",ExpandedCanvasHistory),
    ("expanded project v2 and recovery preserve source bytes",ExpandedCanvasStore),
    ("editable annotation clipboard validation and independent paste history",AnnotationClipboard),
    ("paste offsets advance only on commit and reset by clipboard or document",PasteOffsets),
    ("text click selects first and edits only selected undragged body",TextClicks),
    ("geometry round trip",Geometry),
    ("crop visible geometry",Crop),
    ("history isolation and branching",History),
    ("history no-op redo and 100-step cap",HistoryBounds),
    ("history byte budget",HistoryBytes),
    ("Swift JSON shape and unknown rejection",JsonShape),
    ("actual Swift encoder fixture",SwiftFixture),
    ("project round trip and failure preservation",Store),
    ("source PNG identity and preview retention",PngIdentity),
    ("interrupted replacement backup recovery",InterruptedSave),
    ("linked destination and recovery root rejected",LinkedDestinations),
    ("only recovery backup remains discoverable after crash",RecoveryCrashDiscovery),
    ("recovery versions and corruption",Recovery),
    ("background shortcut and startup policy",BackgroundPolicy),
    ("staged hotkey conflict keeps old registration",StagedHotkeyRegistration),
    ("startup diagnostics preserve failure and tolerate unavailable disk",StartupLogging),
    ("reopen cancels recording selection, never starts encoder",ReopenSelection),
    ("recording controls stay outside physical recording bounds",OutsideRecording),
    ("recording controls survive encoder failure and delayed start",RecordingControls),
    ("region drag completes on release without move/button-state dependency",RegionRelease),
    ("UI scale defaults, roundtrip and invalid value preserve other preferences",UiScalePreferences)
};
var failures=0;
foreach(var (name,run) in tests) { try { run();Console.WriteLine("PASS "+name); }catch(Exception e){failures++;Console.Error.WriteLine("FAIL "+name+": "+e); } }
return failures==0?0:1;
static void Check(bool value,string message="assertion failed") { if(!value)throw new Exception(message); }
static void ExpandedCanvasGeometry()
{
    for(var turns=0;turns<4;turns++){
        var d=new CaptoDocument("canvas",200,80);d.Rotate(turns);d.OutputWidth*=2;d.OutputHeight*=3;
        var sx=d.OutputWidth/d.RotatedSize.X;var sy=d.OutputHeight/d.RotatedSize.Y;
        d.ExpandCanvas(new(-20,-40,300,180));d.Validate();Check(d.SourceWidth==200&&d.SourceHeight==80);
        Check(d.ImageClip==new RectD(0,0,200,80));Check(d.OutputWidth/d.RotatedSize.X==sx&&d.OutputHeight/d.RotatedSize.Y==sy);
        foreach(var p in d.Crop.Corners)Check(d.SourcePoint(d.OutputPoint(p)).DistanceTo(p)<.000001);
        Check(d.Clone().Crop==d.Crop&&d.Clone().ImageClip==d.ImageClip);
    }
}
static void ExpandedCanvasPreview()
{
    for(var turns=0;turns<4;turns++)foreach(var zoom in new[]{.05,.25,1,4}){
        var d=new CaptoDocument("preview",200,80);d.Rotate(turns);d.OutputWidth*=2;d.OutputHeight*=3;
        var original=CaptoJson.WriteDocument(d);var start=d.OutputPoint(new(40,-100));
        foreach(var distance in new[]{0,4,7.9,8.1,200}){
            var arrow=new Annotation{Tool=ToolKind.Arrow,Points=[d.SourcePoint(start),d.SourcePoint(start+new PointD(distance/zoom,0))]};
            var next=CanvasExpansion.Preview(d,arrow,false,zoom);Check((next!=null)==(distance>=8));
            Check(CaptoJson.WriteDocument(d).SequenceEqual(original),"preview mutated committed document");
            if(next!=null){Check(next.ImageClip!=null);foreach(var p in CanvasExpansion.ArrowPoints(arrow))Check(next.Crop.Contains(p));}
        }
    }
    foreach(var tool in Enum.GetValues<ToolKind>()){
        var d=new CaptoDocument("tool",200,80);var o=new Annotation{Tool=tool,Points=[new(-20,-80),new(100,50)],Text="hello"};
        CanvasExpansion.Expand(d,o);Check((d.ImageClip!=null)==CanvasExpansion.CanExpand(tool));
    }
}
static void ExpandedCanvasClip()
{
    var d=new CaptoDocument("clip",100,100);d.ApplyCrop(new(25,25,50,50));d.ExpandCanvas(new(0,0,100,100));
    Check(d.ImageClip==new RectD(25,25,50,50));d.ApplyCrop(new(40,40,20,20));d.ExpandCanvas(new(0,0,100,100));
    Check(d.ImageClip==new RectD(40,40,20,20));d.ApplyCrop(new(0,0,10,10));d.Validate();Check(d.ImageClip==new RectD(0,0,0,0));
    var json=JsonNode.Parse(CaptoJson.WriteDocument(d))!;json["imageClip"]!.AsObject().Remove("width");Throws(()=>CaptoJson.ReadDocument(Encoding.UTF8.GetBytes(json.ToJsonString())));
    d.ImageClip=new(-1,0,1,1);Throws(d.Validate);d.ImageClip=new(0,0,double.NaN,1);Throws(d.Validate);
    var legacy=new CaptoDocument("legacy",100,100);Check(!Encoding.UTF8.GetString(CaptoJson.WriteDocument(legacy)).Contains("imageClip"));legacy.Crop=new(-1,0,100,100);Throws(legacy.Validate);
}
static void ExpandedCanvasHistory()
{
    var d=new CaptoDocument("history",200,80);var h=new DocumentHistory(d);var before=CaptoJson.WriteDocument(d);
    var arrow=new Annotation{Tool=ToolKind.Arrow,Points=[new(40,-100),new(130,50)]};var next=CanvasExpansion.Preview(d,arrow,false,1)!;
    h.Commit("arrow",next);Check(h.Document.OutputHeight>80&&h.UndoName=="arrow");h.Undo();Check(CaptoJson.WriteDocument(h.Document).SequenceEqual(before));h.Redo();Check(h.Document.Crop==next.Crop);
    h.Undo();var bad=h.Document;bad.ExpandCanvas(new(-16000,-16000,32000,32000));Throws(()=>h.Commit("invalid",bad));Check(h.UndoName==null&&h.RedoName=="arrow");Check(CaptoJson.WriteDocument(h.Document).SequenceEqual(before));
    var deleted=next.Clone();deleted.Objects.Clear();h.Commit("delete",deleted);Check(h.Document.Crop==next.Crop,"delete shrank canvas");
}
static void ExpandedCanvasStore()
{
    var root=Path.Combine(Path.GetTempPath(),"CaptoCanvas-"+Guid.NewGuid());Directory.CreateDirectory(root);
    try{
        var d=new CaptoDocument("canvas",200,80);d.ExpandCanvas(new(-30,-80,300,200));var png=SyntheticPng(200,80);var p=new StoredProject(d,png);var store=new ProjectStore();var path=Path.Combine(root,"expanded.capto");store.Save(p,path);
        var read=store.Load(path);Check(read.Source.SequenceEqual(png)&&read.Document.ImageClip==d.ImageClip&&read.Document.Crop==d.Crop);
        var manifestPath=Path.Combine(path,"manifest.json");var original=File.ReadAllBytes(manifestPath);var json=JsonNode.Parse(original)!;Check(json["version"]!.GetValue<int>()==2);
        json["version"]=1;File.WriteAllText(manifestPath,json.ToJsonString());Throws(()=>store.Load(path));File.WriteAllBytes(manifestPath,original);
        var recovery=new RecoveryStore(Path.Combine(root,"recovery"));recovery.Checkpoint(p);var restored=store.Load(recovery.Entries()[0]);Check(restored.Source.SequenceEqual(png)&&restored.Document.Crop==d.Crop);
        var legacyPath=Path.Combine(root,"legacy.capto");store.Save(new(new("v1",200,80),png),legacyPath);Check(JsonNode.Parse(File.ReadAllBytes(Path.Combine(legacyPath,"manifest.json")))!["version"]!.GetValue<int>()==1);
    }finally{Directory.Delete(root,true);}
}
static void RegionRelease()
{
    // No MouseMove state is required: this also covers coalesced moves or a released-button move before MouseUp.
    foreach(var end in new[]{new PointD(300,200),new PointD(5,8)})
    {
        var gesture=new Capto.Windows.Services.RegionSelectionGesture();
        Check(!gesture.MouseDown(new(100,100)));
        Check(gesture.MouseUp(end),"valid drag did not finish on first release");
        Check(!gesture.MouseUp(end),"duplicate release completed twice");
        Check(gesture.Start==new PointD(100,100));
    }
    var click=new Capto.Windows.Services.RegionSelectionGesture();
    Check(!click.MouseUp(new(20,20)),"orphan release completed");
    Check(!click.MouseDown(new(10,10)));Check(!click.MouseUp(new(12,12)),"short click completed");
    Check(click.MouseDown(new(200,150)),"two-click selection was lost");
    Check(click.Start==new PointD(10,10));
    var returned=new Capto.Windows.Services.RegionSelectionGesture();
    returned.MouseDown(new(50,50));Check(!returned.MouseUp(new(50,50)),"return to start completed");
}
static void UiScalePreferences()
{
    var root=Path.Combine(Path.GetTempPath(),"capto-ui-scale-"+Guid.NewGuid());Directory.CreateDirectory(root);
    var path=Path.Combine(root,"preferences.json");
    try
    {
        Near(Capto.Windows.Preferences.Load(path).UiScale,.85);
        File.WriteAllText(path,"{\"launchAtLogin\":false}");
        var legacy=Capto.Windows.Preferences.Load(path);Near(legacy.UiScale,.85);Check(!legacy.LaunchAtLogin);
        foreach(var scale in new[]{.6,.85,1.0,1.25})
        {
            legacy.UiScale=scale;legacy.Style.Width=9;legacy.Save(path);
            var loaded=Capto.Windows.Preferences.Load(path);Near(loaded.UiScale,scale);Near(loaded.Style.Width,9);Check(!loaded.LaunchAtLogin);
        }
        foreach(var scale in new[]{.59,1.26,0,-1})
        {
            File.WriteAllText(path,JsonSerializer.Serialize(new{uiScale=scale,launchAtLogin=false}));
            var loaded=Capto.Windows.Preferences.Load(path);Near(loaded.UiScale,.85);Check(!loaded.LaunchAtLogin);Check(loaded.ToolKeys.Count==11);
        }
    }
    finally{Directory.Delete(root,true);}
}
static void StartupLogging()
{
    var root=Path.Combine(Path.GetTempPath(),"capto-startup-test-"+Guid.NewGuid());
    Directory.CreateDirectory(root);
    try
    {
        Check(Capto.Windows.Services.StartupDiagnostics.UseSoftwareRendering(null));
        Check(Capto.Windows.Services.StartupDiagnostics.UseSoftwareRendering("unknown"));
        Check(!Capto.Windows.Services.StartupDiagnostics.UseSoftwareRendering(" DEFAULT "));
        var old=new string('x',256*1024+1);
        File.WriteAllText(Path.Combine(root,"startup.log"),old);
        var log=new Capto.Windows.Services.StartupDiagnostics(root);
        log.Write("start");log.Write("failed",new InvalidOperationException("synthetic failure"));
        var output=File.ReadAllText(Path.Combine(root,"startup.log"));
        Check(output.Contains("start")&&output.Contains("InvalidOperationException: synthetic failure"));
        Check(File.ReadAllText(Path.Combine(root,"startup.previous.log"))==old);
        new Capto.Windows.Services.StartupDiagnostics(Path.Combine(root,"missing")).Write("must not throw");
    }
    finally {Directory.Delete(root,true);}
}
static void Near(double a,double b) => Check(Math.Abs(a-b)<1e-5,$"{a} != {b}");
static void Throws(Action action) { try {action();}catch{return;}throw new Exception("Expected exception"); }
static CaptoDocument Sample()
{
    var d=new CaptoDocument("繁體中文",1200,800);
    d.Objects.Add(new Annotation { Tool=ToolKind.Text,Points=[new(40,50),new(240,130)],Text="文字框\n第二行" });
    d.Objects.Add(new Annotation { Tool=ToolKind.Stamp,Points=[new(15,15)],Text="舊圖章",Stamp="✓" });
    d.Objects.Add(new Annotation { Tool=ToolKind.Arrow,Points=[new(1,2),new(90,80)] });
    d.Validate();return d;
}
static void Geometry()
{
    for(var t=0;t<4;t++) { var d=Sample();d.ApplyCrop(new(70,40,600,400));d.Rotate(t);d.OutputWidth=913;d.OutputHeight=317;
        foreach(var p in new[]{new PointD(70,40),new PointD(320,230),new PointD(670,440)}) {var q=d.SourcePoint(d.OutputPoint(p));Near(p.X,q.X);Near(p.Y,q.Y);}d.Validate(); }
    var x=new CaptoDocument("x",1000,600);x.OutputWidth=500;x.OutputHeight=300;x.Rotate(1);x.ApplyCrop(new(100,100,400,200));Check(x.OutputWidth==100&&x.OutputHeight==200);
}
static void Crop()
{
    for(var t=0;t<4;t++) {var d=new CaptoDocument("x",1200,800);d.ApplyCrop(new(100,100,600,400));d.Rotate(t);d.OutputWidth=320;d.OutputHeight=180;
        var c=new CropSelection(d);c.Draw(new(20,30),new(280,120));d.ApplyCrop(c.SourceRect(d));Check(d.OutputWidth==260&&d.OutputHeight==90);d.Validate(); }
    var a=new CropSelection(new CaptoDocument("x",1000,800));a.Draw(new(200,200),new(800,600));a.Move(new(-500,900));Check(a.Rect==new RectD(0,400,600,400));a.SetSize(9999,700);Check(a.Rect==new RectD(0,100,1000,700));
}
static void History()
{
    var d=Sample();var h=new DocumentHistory(d);d.Rotate(1);h.Commit("rotate",d);Check(h.UndoName=="rotate");
    d.Rotate(1);Check(h.Document.QuarterTurns==1,"history shared caller mutation");h.Undo();Check(h.Document.QuarterTurns==0);h.Redo();Check(h.Document.QuarterTurns==1);
    h.Undo();var branch=h.Document;branch.Rotate(3);h.Commit("branch",branch);Check(h.RedoName is null);
}
static void JsonShape()
{
    var data=CaptoJson.WriteDocument(Sample());using var json=JsonDocument.Parse(data);var root=json.RootElement;
    Check(root.TryGetProperty("quarterTurns",out _));Check(root.GetProperty("objects")[0].GetProperty("tool").GetString()=="text");
    Check(CaptoJson.ReadDocument(data).Objects[0].TextBox is not null);
    var s=Encoding.UTF8.GetString(data);Throws(()=>CaptoJson.ReadDocument(Encoding.UTF8.GetBytes(s.Replace("\"name\":", "\"futureField\": 42, \"name\":"))));
    Throws(()=>CaptoJson.ReadDocument(Encoding.UTF8.GetBytes(s.Replace("\"tool\": \"text\"","\"tool\": \"futureTool\""))));
    var missing=JsonNode.Parse(data)!;missing["objects"]![0]!.AsObject().Remove("stamp");Throws(()=>CaptoJson.ReadDocument(Encoding.UTF8.GetBytes(missing.ToJsonString())));
}
static void Store()
{
    var root=Path.Combine(Path.GetTempPath(),"CaptoCore-"+Guid.NewGuid());Directory.CreateDirectory(root);
    try {var store=new ProjectStore();var path=Path.Combine(root,"test.capto");var p=new StoredProject(Sample(),SyntheticPng(1200,800));store.Save(p,path);
        var read=store.Load(path);Check(read.Source.SequenceEqual(p.Source));Check(read.Document.Objects[0].Text=="文字框\n第二行");
        var old=File.ReadAllBytes(Path.Combine(path,"document.json"));var bad=read.Document;bad.OutputWidth=-1;Throws(()=>store.Save(new(bad,SyntheticPng(1200,800)),path));Check(File.ReadAllBytes(Path.Combine(path,"document.json")).SequenceEqual(old));
        var asset=Path.Combine(path,"assets","original.png");var outside=Path.Combine(root,"outside.png");File.WriteAllBytes(outside,SyntheticPng(1200,800));File.Delete(asset);File.CreateSymbolicLink(asset,outside);Throws(()=>store.Load(path));File.Delete(asset);File.WriteAllBytes(asset,p.Source);
        File.WriteAllText(Path.Combine(path,"future.dat"),"x");Throws(()=>store.Load(path));Throws(()=>store.Save(p,path));Check(File.Exists(Path.Combine(path,"future.dat")));
    }finally {Directory.Delete(root,true);}
}
static void Recovery()
{
    var root=Path.Combine(Path.GetTempPath(),"CaptoRecovery-"+Guid.NewGuid());
    try {var r=new RecoveryStore(root);var store=new ProjectStore();var d=Sample();var p=new StoredProject(d,SyntheticPng(1200,800));r.Checkpoint(p);d.Rotate(1);r.Checkpoint(p);
        Check(r.Entries().Count==2);var previous=r.Entries().Single(x=>x.Contains("previous"));Check(store.Load(previous).Document.QuarterTurns==0);
        var current=r.Entries().Single(x=>!x.Contains("previous"));File.WriteAllText(Path.Combine(current,"document.json"),"bad");d.Rotate(1);r.Checkpoint(p);
        Check(store.Load(previous).Document.QuarterTurns==0);Check(store.Load(current).Document.QuarterTurns==2);
    }finally {if(Directory.Exists(root))Directory.Delete(root,true);}
}

static void RecoveryCrashDiscovery()
{
    var root=Path.Combine(Path.GetTempPath(),"CaptoRecoveryCrash-"+Guid.NewGuid());
    try {
        var recovery=new RecoveryStore(root);var project=new StoredProject(Sample(),SyntheticPng(1200,800));recovery.Checkpoint(project);
        var current=recovery.Entries().Single();
        Directory.Move(current,Path.Combine(root,".capto-backup-"+Path.GetFileName(current)+"-9999999999999999999-test"));
        var entries=recovery.Entries();Check(entries.Count==1,"only backup vanished from recovery picker");
        Check(new ProjectStore().Load(entries[0]).Document.Id==project.Document.Id);
        // A blocked previous destination must not quarantine valid current.
        var previous=Path.Combine(root,project.Document.Id.ToString().ToUpperInvariant()+".previous.capto");File.WriteAllText(previous,"blocked");
        Throws(()=>recovery.Checkpoint(project));Check(Directory.Exists(current));Check(!Directory.Exists(Path.Combine(root,"quarantine")));
    } finally {if(Directory.Exists(root))Directory.Delete(root,true);}
}

static void SwiftFixture()
{
    var fixture=Path.Combine(AppContext.BaseDirectory,"fixtures","swift-v1-document.json");
    var doc=CaptoJson.ReadDocument(File.ReadAllBytes(fixture));
    Check(doc.Id==Guid.Parse("11111111-2222-3333-4444-555555555555"));
    Check(doc.QuarterTurns==1&&doc.Objects.Count==2&&doc.Objects[0].TextBox is not null&&doc.Objects[1].Tool==ToolKind.Stamp);
    Check(CaptoJson.ReadDocument(CaptoJson.WriteDocument(doc)).Objects[0].Text=="文字框\n第二行");
}

static byte[] SyntheticPng(int width,int height)
{
    using var png=new MemoryStream();png.Write([137,80,78,71,13,10,26,10]);
    var ihdr=new byte[13];BinaryPrimitives.WriteInt32BigEndian(ihdr.AsSpan(0,4),width);BinaryPrimitives.WriteInt32BigEndian(ihdr.AsSpan(4,4),height);ihdr[8]=8;ihdr[9]=6;
    Chunk("IHDR",ihdr);
    using var compressed=new MemoryStream();using(var z=new ZLibStream(compressed,CompressionLevel.Fastest,true)) {var row=new byte[width*4+1];for(var y=0;y<height;y++)z.Write(row);}
    Chunk("IDAT",compressed.ToArray());Chunk("IEND",[]);return png.ToArray();
    void Chunk(string type,byte[] payload) {Span<byte> length=stackalloc byte[4];BinaryPrimitives.WriteInt32BigEndian(length,payload.Length);png.Write(length);var bytes=Encoding.ASCII.GetBytes(type);png.Write(bytes);png.Write(payload);var crcData=new byte[4+payload.Length];bytes.CopyTo(crcData,0);payload.CopyTo(crcData,4);BinaryPrimitives.WriteUInt32BigEndian(length,PngAsset.Crc32(crcData));png.Write(length);}
}

static void HistoryBounds()
{
    var d=new CaptoDocument("bounds",20,20);var h=new DocumentHistory(d);
    for(var n=1;n<=103;n++) {d.OutputWidth=20+n;h.Commit("step "+n,d);}
    h.Undo();Check(h.RedoName=="step 103");h.Commit("no-op",h.Document);Check(h.RedoName=="step 103","no-op destroyed redo");
    h.Redo();var undos=0;while(h.UndoName is not null) {h.Undo();undos++;}Check(undos==100,$"history count {undos}");
}
static void PngIdentity()
{
    var root=Path.Combine(Path.GetTempPath(),"CaptoPng-"+Guid.NewGuid());Directory.CreateDirectory(root);
    try {var store=new ProjectStore();var path=Path.Combine(root,"image.capto");var original=new StoredProject(Sample(),SyntheticPng(1200,800),SyntheticPng(8,8));store.Save(original,path);
        var loaded=store.Load(path);Check(loaded.Preview is not null&&loaded.Preview.SequenceEqual(original.Preview!));
        var copy=Path.Combine(root,"copy.capto");store.Save(loaded,copy);Check(File.ReadAllBytes(Path.Combine(copy,"preview.png")).SequenceEqual(original.Preview!));
        var documentBefore=File.ReadAllBytes(Path.Combine(path,"document.json"));Throws(()=>store.Save(new StoredProject(Sample(),SyntheticPng(100,80)),path));
        Check(File.ReadAllBytes(Path.Combine(path,"document.json")).SequenceEqual(documentBefore));
        var pngPath=Path.Combine(path,"assets","original.png");var corrupt=File.ReadAllBytes(pngPath);corrupt[30]^=1;File.WriteAllBytes(pngPath,corrupt);Throws(()=>store.Load(path));
    }finally {Directory.Delete(root,true);}
}
static void InterruptedSave()
{
    var root=Path.Combine(Path.GetTempPath(),"CaptoCrash-"+Guid.NewGuid());Directory.CreateDirectory(root);
    try {var store=new ProjectStore();var path=Path.Combine(root,"crash.capto");var p=new StoredProject(Sample(),SyntheticPng(1200,800));store.Save(p,path);
        var backup=Path.Combine(root,".capto-backup-crash.capto-9999999999999999999-test");Directory.Move(path,backup);
        var loaded=store.Load(path);Check(loaded.Document.Id==p.Document.Id);Check(Directory.Exists(path)&&!Directory.Exists(backup));
        var stage=Path.Combine(root,".capto-stage-abandoned");Directory.CreateDirectory(stage);File.WriteAllText(Path.Combine(stage,"document.json"),"incomplete");
        var again=store.Load(path);Check(again.Document.Id==p.Document.Id,"abandoned stage hid valid package");
    }finally {Directory.Delete(root,true);}
}

static void HistoryBytes()
{
    var d=new CaptoDocument("budget",100,100);
    var pen=new Annotation { Tool=ToolKind.Pen };
    for(var n=0;n<100000;n++)pen.Points.Add(new(123456.1234,-654321.9876));
    d.Objects.Add(pen);var h=new DocumentHistory(d);
    for(var n=1;n<=11;n++) {d.OutputWidth=100+n;h.Commit("large "+n,d);}
    Check(h.RetainedUndoBytes<=32L*1024*1024,"byte budget exceeded");
    var count=0;while(h.UndoName is not null){h.Undo();count++;}
    Check(count<11&&count>0,$"expected old snapshots pruned, got {count}");
}

static void LinkedDestinations()
{
    var root=Path.Combine(Path.GetTempPath(),"CaptoLinks-"+Guid.NewGuid());Directory.CreateDirectory(root);
    try {var real=Path.Combine(root,"real");Directory.CreateDirectory(real);var linked=Path.Combine(root,"linked");Directory.CreateSymbolicLink(linked,real);
        var p=new StoredProject(Sample(),SyntheticPng(1200,800));var store=new ProjectStore();
        Throws(()=>store.Save(p,Path.Combine(linked,"test.capto")));Check(!Directory.Exists(Path.Combine(real,"test.capto")));
        Throws(()=>new RecoveryStore(linked).Checkpoint(p));Check(!Directory.Exists(Path.Combine(real,p.Document.Id.ToString()+".capto")));
    }finally {Directory.Delete(root,true);}
}

static void BackgroundPolicy()
{
    var tools=new[]{"C","A"};
    Check(BackgroundDecisions.ShortcutError(0x4B,7,tools)==null,"Ctrl+Alt+Shift+K should be valid");
    Check(BackgroundDecisions.ShortcutError(0x43,3,tools)!=null,"Ctrl+Alt+C tool collision");
    Check(BackgroundDecisions.ShortcutError(0x43,2,tools)!=null,"Ctrl+C reserved");
    Check(BackgroundDecisions.ShortcutError(0x43,4,tools)!=null,"Shift+C must not be global");
    Check(BackgroundDecisions.ShortcutError(0x43,8|2,tools)!=null,"Win combination reserved");
    Check(BackgroundDecisions.ShortcutError(0x73,1,tools)!=null,"Alt+F4 reserved");
    Check(BackgroundDecisions.ShortcutError(0x09,1,tools)!=null,"Alt+Tab reserved");
    Check(BackgroundDecisions.ShouldRepairMovedStartup("old-owned","old-owned",true));
    Check(!BackgroundDecisions.ShouldRepairMovedStartup(null,"old-owned",true),"OS-disabled entry must stay disabled");
    Check(!BackgroundDecisions.ShouldRepairMovedStartup("other-install","old-owned",true),"other install must be preserved");
    Check(!BackgroundDecisions.ShouldRepairMovedStartup("old-owned","old-owned",false));
}

static void StagedHotkeyRegistration()
{
    var native=new Dictionary<int,ShortcutRegistration>();
    uint blocked=0;
    StagedHotkeySet? set=null;
    set=new StagedHotkeySet((id,binding)=>{
        if(binding.VirtualKey==blocked)throw new IOException("simulated RegisterHotKey conflict");
        Check(!native.ContainsKey(id),"native ID reused while active");
        if(native.Count>0)Check(set!.Resolve(native.Keys.First())==1101,"old shortcut removed before staging");
        native.Add(id,binding);
    },id=>{Check(native.Remove(id),"unregister missing ID");});
    var old=new ShortcutRegistration(1101,0x4B,7);
    set.Replace([old]);var oldNative=native.Keys.Single();
    set.Replace([old]);Check(native.Keys.Single()==oldNative,"unchanged binding re-registered");
    blocked=0x4C;
    Throws(()=>set.Replace([new ShortcutRegistration(1101,blocked,7)]));
    Check(native.Count==1&&native.ContainsKey(oldNative),"conflict lost old native registration");
    Check(set.Resolve(oldNative)==1101,"conflict lost logical callback mapping");
    blocked=0x4E;
    Throws(()=>set.Replace([new ShortcutRegistration(1101,0x4D,7),new ShortcutRegistration(1102,blocked,7)]));
    Check(native.Count==1&&native.ContainsKey(oldNative),"partial staged registration was not cleaned up");
    blocked=0;
    set.Replace([new ShortcutRegistration(1101,0x4D,7)]);
    Check(native.Count==1&&!native.ContainsKey(oldNative)&&native.Values.Single().VirtualKey==0x4D,"success did not retire old");
    Check(set.Resolve(oldNative)==null&&set.Resolve(native.Keys.Single())==1101,"callback mapping not replaced");
    set.Clear();Check(native.Count==0);
}

static void AnnotationClipboard()
{
    foreach(var tool in Enum.GetValues<ToolKind>().Where(x=>x is not ToolKind.Select and not ToolKind.Crop))
    {
        var original=new Annotation{Tool=tool,Points=[new(10,15),new(110,115)],Text="中文\neditable"};
        var bytes=AnnotationClipboardCodec.Encode(original);
        var copy=AnnotationClipboardCodec.Duplicate(AnnotationClipboardCodec.Decode(bytes),20);
        Check(copy.Id!=original.Id&&copy.Tool==tool&&copy.Text==original.Text&&copy.Points[0]==new PointD(30,35));
        copy.Style.Width=20;Check(original.Style.Width==6);
        var document=new CaptoDocument("source remains",640,480){Objects=[original]};var history=new DocumentHistory(document);
        var next=history.Document;next.Objects.Add(copy);history.Commit("Paste annotation",next);
        Check(history.Document.SourceWidth==640&&history.Document.SourceHeight==480&&history.Document.Objects.Count==2);
        history.Undo();Check(history.Document.Objects.Count==1);history.Redo();Check(history.Document.Objects[1].Id==copy.Id);
    }
    var valid=AnnotationClipboardCodec.Encode(new Annotation{Tool=ToolKind.Arrow,Points=[new(1,2),new(40,50)]});
    foreach(var bad in new[]{Encoding.UTF8.GetBytes("{}"),Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(valid).Replace("\"version\": 1","\"version\": 2")),new byte[AnnotationClipboardCodec.MaximumBytes+1]})
    {var failed=false;try{AnnotationClipboardCodec.Decode(bad);}catch{failed=true;}Check(failed);}
    foreach(var mutate in new Action<JsonNode>[] {node=>node["annotation"]!["points"]![0]!["x"]=1_000_001, node=>node["annotation"]!["tool"]="select", node=>((JsonObject)node["annotation"]!).Remove("style"),node=>node["annotation"]!["unknown"]=true})
    {var node=JsonNode.Parse(valid)!;mutate(node);var failed=false;try{AnnotationClipboardCodec.Decode(JsonSerializer.SerializeToUtf8Bytes(node));}catch{failed=true;}Check(failed);}
}
static void PasteOffsets()
{
    var sequence=new AnnotationPasteSequence();var document=Guid.NewGuid();
    Check(sequence.NextOffset(document,7)==20);Check(sequence.NextOffset(document,7)==20);
    sequence.Committed();Check(sequence.NextOffset(document,7)==40);sequence.Committed();Check(sequence.NextOffset(document,7)==60);
    Check(sequence.NextOffset(document,8)==20);sequence.Committed();Check(sequence.NextOffset(Guid.NewGuid(),8)==20);
    sequence.Committed();sequence.Reset();Check(sequence.NextOffset(document,8)==20);
}
static void TextClicks()
{
    Check(!TextClickInteraction.ShouldEdit(false,true,false,false,true));
    Check(TextClickInteraction.ShouldEdit(true,true,false,false,true));
    Check(!TextClickInteraction.ShouldEdit(true,true,false,true,true));
    Check(!TextClickInteraction.ShouldEdit(true,true,true,false,true));
    Check(!TextClickInteraction.ShouldEdit(true,true,false,false,false));
    Check(!TextClickInteraction.ShouldEdit(true,false,false,false,true));
}

static void ReopenSelection()
{
    var shown = new List<VisibilityMode>();
    var visibility = new CaptureVisibility(shown.Add);
    var token = visibility.Begin(true, true);
    visibility.Reopen();
    Check(token.IsCancellationRequested && shown.SequenceEqual([VisibilityMode.Hide, VisibilityMode.Restore]));
    try { visibility.BeforeEncoderStart(); throw new Exception("accepted cancelled selection"); }
    catch (OperationCanceledException) { }
    visibility.Finish();
    shown.Clear();
    visibility.Begin(false, false);
    visibility.Finish();
    Check(shown.Count == 0, "background screenshot must stay hidden");
}
static void RecordingControls()
{
    var shown = new List<VisibilityMode>();
    var visibility = new CaptureVisibility(shown.Add);
    var token = visibility.Begin(true, true);
    visibility.BeforeEncoderStart();
    Check(shown.Last() == VisibilityMode.Minimize);
    visibility.Reopen();
    Check(!token.IsCancellationRequested && shown.Last()==VisibilityMode.Restore);
    visibility.Finish();
    visibility.Begin(false, true);
    visibility.BeforeEncoderStart();
    Check(shown.Last() == VisibilityMode.Minimize);
    visibility.Finish();
    Check(shown.Last() == VisibilityMode.ShowWithoutActivation);
}

static void OutsideRecording()
{
    var screen=new System.Drawing.Rectangle(-1920,-300,1920,1080);
    var size=new System.Drawing.Size(264,60);
    foreach(var area in new[] { new System.Drawing.Rectangle(-1920,-300,1920,400),
        new System.Drawing.Rectangle(-650,-300,650,1080),new System.Drawing.Rectangle(-1900,0,1880,780) }) {
        var result=RecordingPlacement.Find(area,screen,size);
        Check(result is {} r && screen.Contains(r) && !r.IntersectsWith(area));
    }
    Check(RecordingPlacement.Find(screen,screen,size)==null);
    Check(RecordingPlacement.Find(screen,new(0,0,1280,720),size) is {} external && !external.IntersectsWith(screen));
}
