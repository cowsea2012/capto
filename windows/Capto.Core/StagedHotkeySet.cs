namespace Capto.Core;

public sealed record ShortcutRegistration(int LogicalId,uint VirtualKey,uint Modifiers);

/// <summary>Stages replacement registrations under fresh native IDs before retiring old IDs.</summary>
public sealed class StagedHotkeySet(Action<int,ShortcutRegistration> register,Action<int> unregister)
{
    private readonly Dictionary<int,(ShortcutRegistration Binding,int NativeId)> current=[];
    private int nextNativeId=10000;

    public int? Resolve(int nativeId)
    {
        foreach(var entry in current.Values)if(entry.NativeId==nativeId)return entry.Binding.LogicalId;
        return null;
    }

    public void Replace(IEnumerable<ShortcutRegistration> bindings)
    {
        var wanted=bindings.ToArray();
        if(wanted.Any(x=>x.LogicalId<=0||x.VirtualKey==0||x.Modifiers==0)
            ||wanted.Select(x=>x.LogicalId).Distinct().Count()!=wanted.Length
            ||wanted.Select(x=>(x.VirtualKey,x.Modifiers)).Distinct().Count()!=wanted.Length)
            throw new ArgumentException("快捷鍵識別碼與組合必須有效且互不重複。");

        var staged=new List<(ShortcutRegistration Binding,int NativeId)>();
        try
        {
            foreach(var binding in wanted)
            {
                if(current.TryGetValue(binding.LogicalId,out var existing)&&existing.Binding==binding)continue;
                var nativeId=AllocateId(staged);
                register(nativeId,binding);
                staged.Add((binding,nativeId));
            }
        }
        catch
        {
            foreach(var (_,id) in staged)unregister(id);
            throw; // Existing registrations were never touched.
        }

        var keeping=wanted.Where(x=>current.TryGetValue(x.LogicalId,out var old)&&old.Binding==x)
            .ToDictionary(x=>x.LogicalId,x=>current[x.LogicalId]);
        foreach(var old in current.Values)if(!keeping.ContainsKey(old.Binding.LogicalId))unregister(old.NativeId);
        current.Clear();
        foreach(var pair in keeping)current.Add(pair.Key,pair.Value);
        foreach(var entry in staged)current.Add(entry.Binding.LogicalId,entry);
    }

    private int AllocateId(List<(ShortcutRegistration Binding,int NativeId)> staged)
    {
        for(var count=0;count<=0xBFFF-10000;count++)
        {
            var candidate=nextNativeId++;
            if(nextNativeId>0xBFFF)nextNativeId=10000;
            if(current.Values.All(x=>x.NativeId!=candidate)&&staged.All(x=>x.NativeId!=candidate))return candidate;
        }
        throw new InvalidOperationException("全域快捷鍵識別碼已用盡。");
    }

    public void Clear()
    {
        foreach(var entry in current.Values)unregister(entry.NativeId);
        current.Clear();
    }
}
