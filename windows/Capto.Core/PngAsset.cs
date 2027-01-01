using System.Buffers.Binary;

namespace Capto.Core;

/// <summary>Checks the stored PNG structure and source dimensions before a package is accepted.</summary>
public static class PngAsset
{
    private static ReadOnlySpan<byte> Signature => [137,80,78,71,13,10,26,10];
    public static (int Width,int Height) Validate(ReadOnlySpan<byte> data)
    {
        if(data.Length<45||!data[..8].SequenceEqual(Signature))throw new InvalidDataException("Invalid PNG signature.");
        var offset=8;var first=true;var idat=false;var end=false;var width=0;var height=0;
        while(offset<data.Length)
        {
            if(data.Length-offset<12)throw new InvalidDataException("Truncated PNG chunk.");
            var length=BinaryPrimitives.ReadUInt32BigEndian(data.Slice(offset,4));
            if(length>(uint)(data.Length-offset-12))throw new InvalidDataException("Oversized PNG chunk.");
            var type=data.Slice(offset+4,4);var payload=data.Slice(offset+8,(int)length);
            var saved=BinaryPrimitives.ReadUInt32BigEndian(data.Slice(offset+8+(int)length,4));
            if(saved!=Crc32(data.Slice(offset+4,4+(int)length)))throw new InvalidDataException("PNG CRC mismatch.");
            if(first)
            {
                if(!type.SequenceEqual("IHDR"u8)||length!=13)throw new InvalidDataException("Missing PNG IHDR.");
                width=checked((int)BinaryPrimitives.ReadUInt32BigEndian(payload[..4]));
                height=checked((int)BinaryPrimitives.ReadUInt32BigEndian(payload.Slice(4,4)));
                if(width<=0||height<=0||width>16000||height>16000)throw new InvalidDataException("Invalid PNG dimensions.");
                first=false;
            }
            else if(type.SequenceEqual("IDAT"u8))idat=true;
            else if(type.SequenceEqual("IEND"u8)) { if(length!=0)throw new InvalidDataException("Invalid PNG end.");end=true;offset+=12;break; }
            offset+=checked((int)length)+12;
        }
        if(!end||!idat||offset!=data.Length)throw new InvalidDataException("Incomplete PNG.");
        return (width,height);
    }
    public static uint Crc32(ReadOnlySpan<byte> bytes)
    {
        uint crc=0xffffffff;
        foreach(var value in bytes) {crc^=value;for(var n=0;n<8;n++)crc=(crc&1)!=0?(crc>>1)^0xedb88320:crc>>1;}
        return ~crc;
    }
}
