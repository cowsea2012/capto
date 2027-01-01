using System.Text.Json;
using System.Text.Json.Nodes;

namespace Capto.Core;

/// Editable clipboard payloads deliberately contain no raster or fallback image.
public static class AnnotationClipboardCodec
{
    public const string Format = "app.capto.annotation";
    public const int MaximumBytes = 16 * 1024 * 1024;
    public static byte[] Encode(Annotation annotation)
    {
        var document=new CaptoDocument("Clipboard",1,1){Objects=[annotation]};
        document.Validate();
        var data=JsonSerializer.SerializeToUtf8Bytes(new { version=1, annotation },CaptoJson.Options);
        if(data.Length>MaximumBytes)throw new InvalidDataException("標註剪貼簿過大。");
        return data;
    }
    public static Annotation Decode(byte[] data)
    {
        if(data.Length==0||data.Length>MaximumBytes)throw new InvalidDataException("無效的標註剪貼簿大小。");
        var payload=JsonNode.Parse(data) as JsonObject??throw new InvalidDataException("無效的標註剪貼簿。");
        if(payload.Count!=2||payload["version"]?.GetValue<int>()!=1||payload["annotation"] is not JsonObject annotation)
            throw new InvalidDataException("不支援的標註剪貼簿版本。");
        // Reuse the strict document reader: required nested fields, tool and model limits.
        var document=JsonNode.Parse(CaptoJson.WriteDocument(new CaptoDocument("Clipboard",1,1)))!;
        document["objects"]=new JsonArray(annotation.DeepClone());
        return CaptoJson.ReadDocument(JsonSerializer.SerializeToUtf8Bytes(document)).Objects[0];
    }
    public static Annotation Duplicate(Annotation annotation,double offset)
    {
        var copy=Decode(Encode(annotation));copy.Id=Guid.NewGuid();copy.Move(new(offset,offset));return copy;
    }
}

/// Previewing a paste does not advance the series; only a committed paste does.
public sealed class AnnotationPasteSequence
{
    private Guid? document;
    private uint? clipboard;
    private int count;
    public double NextOffset(Guid documentId,uint clipboardSequence)
    {
        if(document!=documentId||clipboard!=clipboardSequence){document=documentId;clipboard=clipboardSequence;count=0;}
        return 20.0*(count+1);
    }
    public void Committed()=>count++;
    public void Reset(){document=null;clipboard=null;count=0;}
}

public static class TextClickInteraction
{
    public static bool ShouldEdit(bool wasSelected,bool isText,bool isHandle,bool dragged,bool insideBox)
        =>wasSelected&&isText&&!isHandle&&!dragged&&insideBox;
}
