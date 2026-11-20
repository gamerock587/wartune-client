"""Extract only the signed x86 NPAPI DLL; never execute the Flash installer."""
import hashlib
import lzma
from pathlib import Path
import sys
import pefile

installer, destination = map(Path, sys.argv[1:3])
assert hashlib.sha256(installer.read_bytes()).hexdigest() == "136e8244c5098b1c6c24748d81b4fd35355dba0cb68942fbeb31092f823afaa1"
pe = pefile.PE(str(installer))
resources = next(r for r in pe.DIRECTORY_ENTRY_RESOURCE.entries if r.id == 10)
plugin = next(r for r in resources.directory.entries if r.id == 204)
info = plugin.directory.entries[0].data.struct
compressed = pe.get_data(info.OffsetToData, info.Size)
data = lzma.LZMADecompressor(format=lzma.FORMAT_RAW, filters=[{
    "id": lzma.FILTER_LZMA1, "dict_size": 67108864, "lc": 3, "lp": 0, "pb": 2,
}]).decompress(compressed[16:])
assert hashlib.sha256(data).hexdigest() == "7e368e6ff47d9875b678e609db5f4190688512381717aa554686694f98d39c56"
assert pefile.PE(data=data).FILE_HEADER.Machine == 0x14C
destination.write_bytes(data)
