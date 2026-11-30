import sys
sys.path.insert(0, "/mnt/d/TB-9707F_rootfs/rootfs-ubuntu/scripts/t6-voter")
from voter import ChargeCoordinator
from cp_interface import REG, OPMODE

class Joint:
    """把 voter 求值 -> 三个执行器写序列 串成一个原子事务(dry-run)。"""
    def __init__(self):
        self.coord = ChargeCoordinator()
        self.trace = []   # (action, reg_or_name, val, why)
    def _wr(self, what, tgt, val, why): self.trace.append((what, tgt, val, why))
    def transaction(self, label):
        cp_on, ilim, main_iinlim = self.coord.apply()
        if cp_on:
            # 1) 先写 CP 使能, 2) 读回确认(此处用占位), 3) 再放宽 SMB5 IINLIM
            self._wr("CP", REG["OP_MODE"], OPMODE["DIV2_CP"], "OP_MODE=DIV2_CP")
            self._wr("CP", REG["DIV2_3LVL"], 1<<2, "EN_DIV2_CP")
            self._wr("CP", REG["SWITCH_EN"], 0x01, "EN_SWITCHER=1")
            self._wr("READBACK", REG["MODE"], "MODE", "confirm switcher_en & fault==0")
            self._wr("READBACK", REG["FAULT"], 0x00, "confirm no fault")
            self._wr("SMB5", "IINLIM_UA", ilim, "relax main IINLIM AFTER cp confirmed")
        else:
            # 关断: 先收紧主充 IINLIM, 再关 CP
            self._wr("SMB5", "IINLIM_UA", main_iinlim, "tighten main IINLIM first (<=500mA)")
            self._wr("CP", REG["SWITCH_EN"], 0x00, "EN_SWITCHER=0")
            self._wr("CP", REG["DIV2_3LVL"], 0x00, "EN_DIV2_CP=0")
        return cp_on, ilim, main_iinlim

def order_of(trace, pred):
    for i,(w,t,v,why) in enumerate(trace):
        if pred(w,t): return i
    return None

def check_invariant(trace, cp_on):
    """核心: 若本事务放开 SMB5 IINLIM >500mA, 则之前必须已有 EN_SWITCHER=1 + 读回确认。"""
    idx_iinlim = order_of(trace, lambda w,t: w=="SMB5" and t=="IINLIM_UA")
    idx_sw = order_of(trace, lambda w,t: w=="CP" and t==REG["SWITCH_EN"] and True)
    idx_rb = order_of(trace, lambda w,t: w=="READBACK" and t==REG["FAULT"])
    if idx_iinlim is not None:
        v = trace[idx_iinlim][2]
        if isinstance(v,int) and v>500000:
            assert idx_sw is not None and idx_rb is not None and idx_sw < idx_iinlim and idx_rb < idx_iinlim, \
                "违规: 放宽IINLIM前未完成CP使能+读回"
    return True

def run():
    j=Joint(); c=j.coord
    # 建票: PD 3A / CP 4A / FCC 6A
    c.usb_icl.vote("PD", True, 3000000); c.cp_ilim.vote("CP_HW", True, 4000000); c.fcc.vote("BATT", True, 6000000)
    print("== 事务1: 正常快充 ==")
    on,ilim,main = j.transaction("t1")
    for x in j.trace: print("   ",x)
    assert on and ilim==3000000 and main==3000000
    assert check_invariant(j.trace, on)
    print("   顺序: CP使能+读回 先于 放宽IINLIM ✓")

    print("== 事务2: CP过温否决 -> 关 ==")
    j.trace=[]; c.cp_disable.vote("CP_TEMP", True, 0)
    on,ilim,main = j.transaction("t2")
    for x in j.trace: print("   ",x)
    assert on is False and main<=500000
    # 关断顺序: 收紧IINLIM 先于 关CP
    i_iin=order_of(j.trace, lambda w,t: w=="SMB5" and t=="IINLIM_UA")
    i_sw=order_of(j.trace, lambda w,t: w=="CP" and t==REG["SWITCH_EN"])
    assert i_iin is not None and i_sw is not None and i_iin < i_sw, "关断: 必须先收紧IINLIM再关CP"
    print("   顺序: 收紧IINLIM 先于 关CP ✓")

    print("== 事务3: 还票恢复 ==")
    j.trace=[]; c.cp_disable.vote("CP_TEMP", False, 0)
    on,ilim,main=j.transaction("t3"); 
    for x in j.trace: print("   ",x)
    assert on and main==3000000 and check_invariant(j.trace,on)
    print("   恢复顺序 OK")

    # 穷举: 任何否决组合, 若 cp_on 则必先CP后IINLIM; 若关则先IINLIM后关CP
    import itertools
    for combo in itertools.product([False,True],repeat=2):
        jj=Joint(); cc=jj.coord
        cc.usb_icl.vote("PD",True,3000000); cc.cp_ilim.vote("CP_HW",True,4000000); cc.fcc.vote("BATT",True,6000000)
        cc.cp_disable.vote("CP_TEMP",combo[0],0); cc.cp_disable.vote("BATT_TEMP",combo[1],0)
        on,ilim,main=jj.transaction("x")
        check_invariant(jj.trace,on)
        if on:
            i_sw=order_of(jj.trace,lambda w,t:w=="CP" and t==REG["SWITCH_EN"]); i_iin=order_of(jj.trace,lambda w,t:w=="SMB5" and t=="IINLIM_UA")
            assert i_sw<i_iin
        else:
            i_iin=order_of(jj.trace,lambda w,t:w=="SMB5" and t=="IINLIM_UA"); i_sw=order_of(jj.trace,lambda w,t:w=="CP" and t==REG["SWITCH_EN"])
            assert i_iin<i_sw
    print("穷举 4 组否决组合: 时序不变量全部成立")
    print("JOINT DRY-RUN PASSED (零写入)")

run()
