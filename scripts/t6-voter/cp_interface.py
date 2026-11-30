"""SMB1396 CP 泵接口层参考实现 —— 地面试车：只读解析 + 使能序列干跑(dry-run)。不写任何寄存器。"""
REG = dict(REV=0x2603, INPUT=0x2609, IRQ=0x2610, MODE=0x2641, WIN=0x2642, VIN=0x2643,
           FAULT=0x2644, BUCK_CC=0x2645, ICL=0x2646, CFG2=0x2636, SUSPEND=0x2630,
           SWITCH_EN=0x2631, DIV2_3LVL=0x2632, CFG0=0x2634, OP_MODE=0x2635,
           NOLOCK=0x2637, TRIGGER=0x2639, TEMP=0x2683)
MODE_BITS = dict(SMB_EN=7, PRE_EN_DCDC=6, DIV2_EN_SLAVE=5, LCM_EN=4, DIV2_EN=3, BUCK_EN=2, CFLY_SS_DONE=1, DCDC_EN=0)
VIN_BITS  = dict(USB_IN_OVLO=3, WLS_IN_OVLO=2, USB_IN_UVLO=1, WLS_IN_UVLO=0)
FAULT_BITS= dict(VOUT_OV_3LVL=5, VOUT_UV=4, ITERM_3LVL=3, DIV2_IREV=2, TEMP_SHDWN=1, CFLY_HARD_FAULT=0)
IRQ_BITS  = dict(USB_IN_OVLO=7, WLS_IN_OVLO=6, USB_IN_UVLO=5, WLS_IN_UVLO=4, DIV2_IREV=3, VOL_UV=2, TEMP_SHUTDOWN=1, CFLY_HARD_FAULT=0)
OPMODE = dict(DISABLED=0, THREE_LVL=1, COMBO=2, DIV2_CP=3)

def decode(val, bitmap): return sorted(k for k,b in bitmap.items() if val & (1<<b))

def parse_status(d):
    return dict(
        accessible = d[REG["REV"]] not in (0x00,0xFF), revision = d[REG["REV"]],
        input = decode(d[REG["INPUT"]], dict(USB_IN=1, WLS_IN=0)),
        irq = decode(d[REG["IRQ"]], IRQ_BITS), mode = decode(d[REG["MODE"]], MODE_BITS),
        vin_fault = decode(d[REG["VIN"]], VIN_BITS), fault = decode(d[REG["FAULT"]], FAULT_BITS),
        switcher_en = bool(d[REG["SWITCH_EN"]] & 0x01), op_mode = d[REG["OP_MODE"]] & 0x07)

class DryRun:
    def __init__(self): self.writes=[]
    def write(self, reg, mask, val, why): self.writes.append((reg,mask,val,why))
    def regs(self): return [w[0] for w in self.writes]

def enable_sequence(dry):
    dry.write(REG["OP_MODE"], 0x07, OPMODE["DIV2_CP"], "set OP_MODE=DIV2_CP")
    dry.write(REG["DIV2_3LVL"], 1<<2, 1<<2, "EN_DIV2_CP")
    dry.write(REG["SWITCH_EN"], 0x01, 0x01, "EN_SWITCHER")

def disable_sequence(dry):
    dry.write(REG["SWITCH_EN"], 0x01, 0x00, "EN_SWITCHER=0")
    dry.write(REG["DIV2_3LVL"], 1<<2, 0x00, "EN_DIV2_CP=0")

def demo():
    real = {REG["REV"]:0x03, REG["INPUT"]:0x00, REG["IRQ"]:0x30, REG["MODE"]:0x08,
            REG["VIN"]:0x03, REG["FAULT"]:0x00, REG["SWITCH_EN"]:0x00, REG["OP_MODE"]:0x02}
    st = parse_status(real)
    print("解析真实dump:", st)
    assert st["accessible"] and st["fault"]==[] and st["switcher_en"] is False
    assert st["irq"]==["USB_IN_UVLO","WLS_IN_UVLO"], st["irq"]
    assert st["vin_fault"]==["USB_IN_UVLO","WLS_IN_UVLO"]
    print("  器件可访问, 无fault, switcher关, UVLO符合无输入")

    dry = DryRun(); enable_sequence(dry)
    print("使能干跑序列:")
    for r,m,v,w in dry.writes: print("   ", hex(r),hex(m),hex(v),w)
    rs = dry.regs()
    assert rs.index(REG["OP_MODE"]) < rs.index(REG["SWITCH_EN"]), "OP_MODE 必须先于 SWITCH_EN"
    assert rs.index(REG["DIV2_3LVL"]) < rs.index(REG["SWITCH_EN"]), "EN_DIV2_CP 必须先于 SWITCH_EN"
    print("  顺序断言: OP_MODE / EN_DIV2_CP 均先于 EN_SWITCHER OK")

    dry2 = DryRun(); disable_sequence(dry2)
    print("关断干跑序列:")
    for r,m,v,w in dry2.writes: print("   ", hex(r),hex(m),hex(v),w)
    rs2 = dry2.regs()
    assert rs2.index(REG["SWITCH_EN"]) < rs2.index(REG["DIV2_3LVL"]), "关断必须先关 SWITCHER 再关 DIV2"
    print("  顺序断言: EN_SWITCHER=0 先于 EN_DIV2_CP=0 OK")
    print("ALL INTERFACE DRY-RUN PASSED (未写任何寄存器)")

if __name__=="__main__": demo()
