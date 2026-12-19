#!/usr/bin/env python3
"""Stdlib-only APK scanner: parse binary AndroidManifest.xml (AXML)."""
import zipfile, struct, json, os, glob, sys
from pathlib import Path

import sys as _sys
APK_ROOT = Path(_sys.argv[1]) if len(_sys.argv)>1 else Path.home() / "workspace/s26-port/laptop/assets/apks"
OUT = Path(_sys.argv[2]) if len(_sys.argv)>2 else Path(__file__).parent / "apk-scan.json"

# AXML constants
RES_STRING_POOL_TYPE = 0x0001
RES_XML_TYPE = 0x0003
RES_XML_START_NAMESPACE_TYPE = 0x0100
RES_XML_END_NAMESPACE_TYPE = 0x0101
RES_XML_START_ELEMENT_TYPE = 0x0102
RES_XML_END_ELEMENT_TYPE = 0x0103
RES_XML_CDATA_TYPE = 0x0104
RES_XML_RESOURCE_MAP_TYPE = 0x0180

TYPE_NULL=0x00; TYPE_REFERENCE=0x01; TYPE_ATTRIBUTE=0x02; TYPE_STRING=0x03
TYPE_FLOAT=0x04; TYPE_DIMENSION=0x05; TYPE_FRACTION=0x06; TYPE_DYNAMIC_REFERENCE=0x07
TYPE_INT_DEC=0x10; TYPE_INT_HEX=0x11; TYPE_INT_BOOLEAN=0x12
TYPE_FIRST_COLOR_INT=0x1c; TYPE_LAST_COLOR_INT=0x1f

def u16(b,o): return struct.unpack_from('<H',b,o)[0]
def u32(b,o): return struct.unpack_from('<I',b,o)[0]
def i32(b,o): return struct.unpack_from('<i',b,o)[0]

class StringPool:
    def __init__(self, data, off):
        self.strings=[]
        try:
            hdr_size=u16(data,off+2); chunk_size=u32(data,off+4)
            string_count=u32(data,off+8); style_count=u32(data,off+12)
            flags=u32(data,off+16); strings_start=u32(data,off+20)
            self.utf8 = bool(flags & (1<<8))
            offsets=[u32(data,off+hdr_size+i*4) for i in range(string_count)]
            base=off+strings_start
            for so in offsets:
                p=base+so
                try:
                    if self.utf8:
                        # utf8: u8/u16 len (chars), u8/u16 len (bytes)
                        def read_len(p):
                            v=data[p]
                            if v & 0x80: return ((v&0x7f)<<8)|data[p+1], p+2
                            return v, p+1
                        _,p2=read_len(p); blen,p3=read_len(p2)
                        s=data[p3:p3+blen].decode('utf-8',errors='replace')
                    else:
                        l=u16(data,p); p+=2
                        if l & 0x8000:
                            l=((l&0x7fff)<<16)|u16(data,p); p+=2
                        s=data[p:p+l*2].decode('utf-16-le',errors='replace')
                    self.strings.append(s)
                except Exception:
                    self.strings.append("")
        except Exception as e:
            self.error=str(e)
    def get(self, idx):
        if idx==0xFFFFFFFF or idx<0 or idx>=len(self.strings): return None
        return self.strings[idx]

def parse_axml(data):
    """Return dict or raise."""
    if len(data)<8 or u16(data,0)!=RES_XML_TYPE:
        # may be plain text xml?
        try:
            txt=data[:200].decode('utf-8',errors='strict')
            if '<manifest' in data[:5000].decode('utf-8',errors='ignore'):
                return {"_plain_xml": True}
        except: pass
        raise ValueError(f"not AXML (type={u16(data,0) if len(data)>=2 else '?'})")
    pool=None
    result={"package":None,"versionName":None,"versionCode":None,"sharedUserId":None,
            "minSdkVersion":None,"targetSdkVersion":None,"maxSdkVersion":None,
            "uses_library":[],"uses_library_optional":[],"permissions":[],"features":[]}
    off=8  # after xml header (type,headerSize,size)
    # headerSize at 2, size at 4
    while off+8 <= len(data):
        ctype=u16(data,off); hdr_size=u16(data,off+2); chunk_size=u32(data,off+4)
        if chunk_size<8: break
        if ctype==RES_STRING_POOL_TYPE:
            pool=StringPool(data,off)
        elif ctype==RES_XML_START_ELEMENT_TYPE and pool is not None:
            # ResXMLTree_attrExt after node header: lineNumber(4)+comment(4) then ns(4) name(4) attributeStart(2) attributeSize(2) attributeCount(2) idIndex(2) classIndex(2) styleIndex(2)
            node_off=off+hdr_size  # hdr_size typically 16
            # Actually node header is 16 bytes (type2,hdr2,size4,line4,comment4); attrExt follows
            try:
                ns_idx=u32(data,node_off); name_idx=u32(data,node_off+4)
                attr_start=u16(data,node_off+8); attr_size=u16(data,node_off+10); attr_count=u16(data,node_off+12)
                elem=pool.get(name_idx) or ""
                attrs={}
                for i in range(attr_count):
                    ao=node_off+attr_start+i*attr_size
                    if ao+20>off+chunk_size: break
                    a_ns=u32(data,ao); a_name=u32(data,ao+4); a_raw=u32(data,ao+8)
                    # typed value: size(2) res0(1) dataType(1) data(4)
                    v_size=u16(data,ao+12); v_type=data[ao+15]; v_data=u32(data,ao+16)
                    aname=pool.get(a_name) or f"attr_{a_name}"
                    if a_raw!=0xFFFFFFFF:
                        val=pool.get(a_raw)
                    elif v_type==TYPE_STRING:
                        val=pool.get(v_data)
                    elif v_type in (TYPE_INT_DEC,TYPE_INT_HEX):
                        val=i32(data,ao+16)
                    elif v_type==TYPE_INT_BOOLEAN:
                        val=bool(v_data)
                    elif v_type==TYPE_REFERENCE:
                        val=f"@0x{v_data:08x}"
                    else:
                        val=v_data
                    attrs[aname]=val
                # interpret
                if elem=="manifest":
                    result["package"]=attrs.get("package")
                    result["versionName"]=attrs.get("versionName")
                    vc=attrs.get("versionCode")
                    result["versionCode"]=vc
                    result["sharedUserId"]=attrs.get("sharedUserId")
                    # versionName may be reference -> keep raw
                    if isinstance(result["versionName"],str) and result["versionName"].startswith("@"):
                        result["versionName_ref"]=result["versionName"]; result["versionName"]=None
                elif elem=="uses-sdk":
                    result["minSdkVersion"]=attrs.get("minSdkVersion")
                    result["targetSdkVersion"]=attrs.get("targetSdkVersion")
                    result["maxSdkVersion"]=attrs.get("maxSdkVersion")
                elif elem=="uses-library":
                    nm=attrs.get("name"); req=attrs.get("required", True)
                    if nm:
                        if req is False: result["uses_library_optional"].append(nm)
                        else: result["uses_library"].append(nm)
                elif elem=="uses-permission":
                    nm=attrs.get("name")
                    if nm: result["permissions"].append(nm)
                elif elem=="uses-feature":
                    nm=attrs.get("name")
                    if nm: result["features"].append(nm)
            except Exception as e:
                result.setdefault("_elem_errors",[]).append(str(e))
        off+=chunk_size
    return result

def scan_apk(path):
    rec={"path":str(path),"file":path.name,"size_bytes":path.stat().st_size,
         "parse_ok":False,"parse_error":None,"package":None,"versionName":None,"versionCode":None,
         "sharedUserId":None,"minSdkVersion":None,"targetSdkVersion":None,
         "native_abis":[],"native_libs":[],"uses_library":[],"uses_library_optional":[],
         "permissions_count":0,"features":[],"has_classes_dex":False,"dex_files":[]}
    try:
        with zipfile.ZipFile(path) as z:
            names=z.namelist()
            rec["zip_entries"]=len(names)
            abis=set(); libs=[]
            for n in names:
                if n.startswith("lib/"):
                    parts=n.split("/")
                    if len(parts)>=3:
                        abis.add(parts[1]); libs.append(n)
                if n=="classes.dex" or (n.startswith("classes") and n.endswith(".dex")):
                    rec["dex_files"].append(n)
            rec["native_abis"]=sorted(abis); rec["native_libs"]=sorted(libs)
            rec["has_classes_dex"]=len(rec["dex_files"])>0
            # manifest
            try:
                data=z.read("AndroidManifest.xml")
                parsed=parse_axml(data)
                rec["parse_ok"]=True
                for k in ("package","versionName","versionCode","sharedUserId","minSdkVersion","targetSdkVersion","maxSdkVersion","uses_library","uses_library_optional","features"):
                    if k in parsed: rec[k]=parsed[k]
                rec["permissions_count"]=len(parsed.get("permissions",[]))
                rec["permissions"]=parsed.get("permissions",[])
                if "_plain_xml" in parsed: rec["parse_error"]="plain-text XML manifest (unexpected)"
                if "_elem_errors" in parsed: rec["parse_error"]="; ".join(parsed["_elem_errors"][:3])
                # versionName ref?
                if "versionName_ref" in parsed: rec["versionName_ref"]=parsed["versionName_ref"]
            except KeyError:
                rec["parse_error"]="AndroidManifest.xml missing from zip"
            except Exception as e:
                rec["parse_error"]=f"{type(e).__name__}: {e}"
    except Exception as e:
        rec["parse_error"]=f"zip: {type(e).__name__}: {e}"
    rec["size_mb"]=round(rec["size_bytes"]/1048576,3)
    rec["size_kb"]=round(rec["size_bytes"]/1024,1)
    return rec

def main():
    apks=sorted(APK_ROOT.rglob("*.apk"))
    print(f"found {len(apks)} APKs under {APK_ROOT}")
    records=[]
    for p in apks:
        r=scan_apk(p)
        records.append(r)
        print(f"{'OK ' if r['parse_ok'] else 'FAIL'} {r['file']:45s} pkg={r['package']} v={r['versionName']} min={r['minSdkVersion']} tgt={r['targetSdkVersion']} uid={r['sharedUserId']} abis={r['native_abis']} {r['size_mb']}MB {r['parse_error'] or ''}")
    out={"scan_root":str(APK_ROOT),"apk_count":len(records),"records":records}
    OUT.write_text(json.dumps(out,indent=2))
    print(f"wrote {OUT}")

if __name__=="__main__": main()
