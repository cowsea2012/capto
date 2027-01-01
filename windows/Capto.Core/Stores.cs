using System.Text.Json;

namespace Capto.Core;

public sealed record StoredProject(CaptoDocument Document,byte[] Source,byte[]? Preview=null);
public sealed class ProjectStore
{
    private sealed record Manifest(int Version,Guid DocumentID,string Asset);
    private const int DocumentLimit=32*1024*1024;
    private const int AssetLimit=256*1024*1024;
    private static void RequirePlainDirectory(string path)
    {
        if(!Directory.Exists(path))throw new DirectoryNotFoundException(path);
        if(new DirectoryInfo(path).Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("Linked project directory is unsupported.");
    }
    private static byte[] ReadChild(string root,string relative,int limit)
    {
        var parts=relative.Split('/');var path=root;
        foreach(var part in parts[..^1]) { path=Path.Combine(path,part);RequirePlainDirectory(path); }
        path=Path.Combine(path,parts[^1]);var info=new FileInfo(path);
        if(!info.Exists||info.Attributes.HasFlag(FileAttributes.ReparsePoint)||info.Length>limit)throw new InvalidDataException("Missing, linked, or oversized project resource: "+relative);
        return File.ReadAllBytes(path);
    }
    private static void RecoverInterruptedSave(string path)
    {
        if(Directory.Exists(path)||File.Exists(path))return;
        var parent=Path.GetDirectoryName(path)!;
        if(!Directory.Exists(parent))return;
        var prefix=".capto-backup-"+Path.GetFileName(path)+"-";
        var candidates=Directory.EnumerateDirectories(parent,prefix+"*",SearchOption.TopDirectoryOnly).OrderByDescending(x=>x,StringComparer.Ordinal).ToArray();
        foreach(var backup in candidates) {
            try { _=LoadUnrecovered(backup);Directory.Move(backup,path);return; }
            catch(Exception error) when(error is InvalidDataException or JsonException or IOException) { /* Try another intact backup; never delete any. */ }
        }
    }
    public StoredProject Load(string path)
    {
        path=Path.GetFullPath(path);RecoverInterruptedSave(path);return LoadUnrecovered(path);
    }
    private static StoredProject LoadUnrecovered(string path)
    {
        RequirePlainDirectory(path);
        var manifest=JsonSerializer.Deserialize<Manifest>(ReadChild(path,"manifest.json",65536),CaptoJson.Options)??throw new InvalidDataException("Invalid manifest.");
        if(manifest.Version is <1 or >2||manifest.Asset!="assets/original.png")throw new InvalidDataException("Unsupported project version or asset path.");
        var doc=CaptoJson.ReadDocument(ReadChild(path,"document.json",DocumentLimit));
        if((manifest.Version==2)!=(doc.ImageClip!=null))throw new InvalidDataException("Project version and canvas data differ.");
        if(doc.Id!=manifest.DocumentID)throw new InvalidDataException("Project ID mismatch.");
        var source=ReadChild(path,manifest.Asset,AssetLimit);
        var imageSize=PngAsset.Validate(source);
        if(imageSize.Width!=doc.SourceWidth||imageSize.Height!=doc.SourceHeight)throw new InvalidDataException("Source PNG dimensions differ from document.");
        // Reject all unrecognized package members so a future format is never silently truncated by save.
        var names=Directory.EnumerateFileSystemEntries(path).Concat(Directory.EnumerateFileSystemEntries(Path.Combine(path,"assets"))).Select(p=>Path.GetRelativePath(path,p).Replace('\\','/')).ToHashSet(StringComparer.Ordinal);
        var allowed=new HashSet<string>(StringComparer.Ordinal){"manifest.json","document.json","assets","assets/original.png","preview.png"};
        if(names.Except(allowed).Any())throw new InvalidDataException("Unsupported package member.");
        var preview=names.Contains("preview.png")?ReadChild(path,"preview.png",AssetLimit):null;
        return new(doc,source,preview);
    }
    public void Save(StoredProject project,string path,byte[]? preview=null)
    {
        project.Document.Validate();
        preview ??= project.Preview;
        if(project.Source is null||project.Source.Length>AssetLimit||preview?.Length>AssetLimit)throw new InvalidDataException("Oversized or missing raster asset.");
        var imageSize=PngAsset.Validate(project.Source);
        if(imageSize.Width!=project.Document.SourceWidth||imageSize.Height!=project.Document.SourceHeight)throw new InvalidDataException("Source PNG dimensions differ from document.");
        path=Path.GetFullPath(path);var parent=Path.GetDirectoryName(path)??throw new InvalidDataException("Invalid project path.");
        Directory.CreateDirectory(parent);
        if(new DirectoryInfo(parent).Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("Linked destination parent is unsupported.");
        RecoverInterruptedSave(path);
        var stage=Path.Combine(parent,".capto-stage-"+Guid.NewGuid().ToString("N"));
        var backup=Path.Combine(parent,".capto-backup-"+Path.GetFileName(path)+"-"+DateTime.UtcNow.Ticks.ToString("D19")+"-"+Guid.NewGuid().ToString("N"));
        var movedOld=false;var movedNew=false;
        try {
            Directory.CreateDirectory(Path.Combine(stage,"assets"));
            File.WriteAllBytes(Path.Combine(stage,"manifest.json"),JsonSerializer.SerializeToUtf8Bytes(new Manifest(project.Document.ImageClip==null?1:2,project.Document.Id,"assets/original.png"),CaptoJson.Options));
            File.WriteAllBytes(Path.Combine(stage,"document.json"),CaptoJson.WriteDocument(project.Document));
            File.WriteAllBytes(Path.Combine(stage,"assets","original.png"),project.Source);
            if(preview is not null)File.WriteAllBytes(Path.Combine(stage,"preview.png"),preview);
            _=Load(stage);
            if(Directory.Exists(path)) { _=Load(path);Directory.Move(path,backup);movedOld=true; }
            else if(File.Exists(path))throw new IOException("Project path is a file.");
            Directory.Move(stage,path);movedNew=true;
            if(movedOld) { try { Directory.Delete(backup,true); } catch(IOException) { /* Saved target is valid; retain an old backup for later cleanup. */ } }
        } catch {
            if(movedOld&&!movedNew&&Directory.Exists(backup))Directory.Move(backup,path);
            throw;
        } finally { if(Directory.Exists(stage))Directory.Delete(stage,true); }
    }
}
public sealed class RecoveryStore
{
    public string Root { get; }
    private readonly ProjectStore store=new();
    public RecoveryStore(string root) { Root=Path.GetFullPath(root); }
    public void Checkpoint(StoredProject project)
    {
        Directory.CreateDirectory(Root);
        if(new DirectoryInfo(Root).Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("Linked recovery root is unsupported.");
        var id=project.Document.Id.ToString().ToUpperInvariant();
        var current=Path.Combine(Root,id+".capto");var previous=Path.Combine(Root,id+".previous.capto");
        string? quarantined=null;
        if(Directory.Exists(current)) {
            StoredProject? valid=null;
            try { valid=store.Load(current); }
            catch(Exception error) when(error is InvalidDataException or JsonException or FileNotFoundException or DirectoryNotFoundException) {
                var quarantine=Path.Combine(Root,"quarantine");Directory.CreateDirectory(quarantine);
                quarantined=Path.Combine(quarantine,id+"-"+Guid.NewGuid().ToString("N")+".capto");
                Directory.Move(current,quarantined);
            }
            // A failure writing previous is a storage error, not evidence current is corrupt.
            // Keep the valid current in place and propagate the error to the caller.
            if(valid is not null)store.Save(valid,previous);
        }
        try { store.Save(project,current); }
        catch { if(quarantined is not null&&!Directory.Exists(current))Directory.Move(quarantined,current);throw; }
    }
    public IReadOnlyList<string> Entries()
    {
        if(!Directory.Exists(Root))return [];
        if(new DirectoryInfo(Root).Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("Linked recovery root is unsupported.");
        // A crash between the two directory renames can leave only a backup. Recover it
        // before enumeration, so the user's only saved state remains discoverable.
        foreach(var backup in Directory.EnumerateDirectories(Root,".capto-backup-*",SearchOption.TopDirectoryOnly).ToArray()) {
            var match=System.Text.RegularExpressions.Regex.Match(Path.GetFileName(backup),@"^\.capto-backup-([0-9a-fA-F-]{36}(?:\.previous)?\.capto)-");
            if(!match.Success)continue;
            var target=Path.Combine(Root,match.Groups[1].Value);
            if(Directory.Exists(target))continue;
            try { _=store.Load(target); }
            catch(Exception ex) when(ex is InvalidDataException or JsonException or IOException) { /* Retain evidence; no destructive fallback. */ }
        }
        return Directory.EnumerateDirectories(Root,"*.capto",SearchOption.TopDirectoryOnly).OrderByDescending(Directory.GetLastWriteTimeUtc).ToArray();
    }
    public void Remove(Guid id)
    {
        var key=id.ToString().ToUpperInvariant();
        foreach(var suffix in new[]{".capto",".previous.capto"}) { var path=Path.Combine(Root,key+suffix);if(Directory.Exists(path))Directory.Delete(path,true); }
    }
}
