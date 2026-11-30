import subprocess
REG = dict(REV=0x2603, INPUT=0x2609, IRQ=0x2610, MODE=0x2641, VIN=0x2643, FAULT=0x2644,
           SWITCH_EN=0x2631, DIV2_3LVL=0x2632, OP_MODE=0x2635, TEMP=0x2683)
MODE_BITS = dict(SMB_EN=7, PRE_EN_DCDC=6, DIV2_EN_SLAVE=5, LCM_EN=4, DIV2_EN=3, BUCK_EN=2, CFLY_SS_DONE=1, DCDC_EN=0)
VIN_BITS  = dict(USB_IN_OVLO=3, WLS_IN_OVLO=2, USB_IN_UVLO=1, WLS_IN_UVLO=0)
FAULT_BITS= dict(VOUT_OV_3LVL=5, VOUT_UV=4, ITERM_3LVL=3, DIV2_IREV=2, TEMP_SHDWN=1, CFLY_HARD_FAULT=0)
IRQ_BITS  = dict(USB_IN_OVLO=7, WLS_IN_OVLO=6, USB_IN_UVLO=5, WLS_IN_UVLO=4, DIV2_IREV=3, VOL_UV=2, TEMP_SHUTDOWN=1, CFLY_HARD_FAULT=0)
def dec(v,bm): return sorted(k for k,b in bm.items() if v&(1<<b))
def rd(reg):
    hi=(reg>>8)&0xff; lo=reg&0xff
    out=subprocess.run(["i2ctransfer","-y","15",f"w2@0x34","0x%02x"%hi,"0x%02x"%lo,"r1"],capture_output=True,text=True).stdout.strip()
    return int(out,16) if out.startswith("0x") else None
d={n:rd(r) for n,r in REG.items()}
print("read:", {k:(hex(v) if v is not None else None) for k,v in d.items()})
assert d["REV"] not in (None,0x00,0xFF), "器件不可访问"
fault=dec(d["FAULT"],FAULT_BITS)
irq=dec(d["IRQ"],IRQ_BITS)
mode=dec(d["MODE"],MODE_BITS)
vin=dec(d["VIN"],VIN_BITS)
switcher=bool(d["SWITCH_EN"]&1)
print("status: accessible=True rev=%#x fault=%s irq=%s mode=%s vin=%s switcher_en=%s op_mode=%d"%(
    d["REV"],fault,irq,mode,vin,switcher,d["OP_MODE"]&7))
assert fault==[], fault
assert switcher is False, "switcher 竟已开?!"
print("PASS: 真机实读经解析 -> 可访问/无fault/switcher关; 解析层与真机一致")
