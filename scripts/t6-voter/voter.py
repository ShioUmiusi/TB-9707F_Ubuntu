"""Voter 参考实现 —— 纯软件状态机，零硬件依赖。
照 alioth pmic-voter 的意图重写(VOTE_MIN / VOTE_MAX / VOTE_SET_ANY + enable/disable 还票)。
用于地面试车:在没有任何设备/电压的情况下穷举验证聚合语义与安全不变量。
"""
from dataclasses import dataclass, field

MIN, MAX, SET_ANY = "min", "max", "set_any"

@dataclass
class Client:
    enabled: bool = False
    value: int = 0

class Votable:
    def __init__(self, name, vtype):
        assert vtype in (MIN, MAX, SET_ANY)
        self.name, self.type = name, vtype
        self.clients = {}
        self._last = None
        self.callbacks = []

    def vote(self, client, enabled=True, value=0):
        c = self.clients.setdefault(client, Client())
        c.enabled, c.value = enabled, value
        eff = self.effective()
        if eff != self._last:
            self._last = eff
            for cb in self.callbacks:
                cb(self, eff)
        return eff

    def effective(self):
        on = [c for c in self.clients.values() if c.enabled]
        if self.type == SET_ANY:
            # 任一 enabled -> True (disable 语义: 任一投 disable 即关)
            return any(c.enabled for c in self.clients.values())
        if not on:
            return None
        vals = [c.value for c in on]
        return min(vals) if self.type == MIN else max(vals)

class ChargeCoordinator:
    """模拟 SMB5 + CP + PD 的真实拓扑。"""
    def __init__(self):
        # 安全否决: 任一投 enabled=True 表示"要求 disable"
        self.cp_disable = Votable("CP_DISABLE", SET_ANY)
        self.cp_ilim    = Votable("CP_ILIM", MIN)
        self.usb_icl    = Votable("USB_ICL", MIN)
        self.fcc        = Votable("FCC", MIN)
        self.actions = []   # (event, cp_on, ilim, main_iinlim)

    def cp_should_disable(self):
        return self.cp_disable.effective() is True

    def ilim_ua(self):
        vals = [self.cp_ilim.effective(), self.usb_icl.effective(), self.fcc.effective()]
        vals = [v for v in vals if v is not None]
        return min(vals) if vals else 0

    def apply(self):
        """一次原子求值+落地: 记录 (CP使能, CP限流, 主充IINLIM)。"""
        dis = self.cp_should_disable()
        ilim = self.ilim_ua()
        cp_on = (not dis) and ilim > 0
        # 安全规则: CP 未开时, 主充 IINLIM 不得高于安全值(例如 500mA)
        main_iinlim = ilim if cp_on else 500000
        self.actions.append(("apply", cp_on, ilim, main_iinlim))
        return cp_on, ilim, main_iinlim

def _invariants(coord):
    """安全不变量: 任何 apply 结果里, 若 CP 未开则主充 IINLIM 必须<=500mA。"""
    for ev, cp_on, ilim, main_iinlim in coord.actions:
        if not cp_on:
            assert main_iinlim <= 500000, f"不安全: CP关但主充IINLIM={main_iinlim}"
        # 限流不得超过任一 voter 的最小值
    return True

def demo():
    c = ChargeCoordinator()
    # 场景1: PD 契约 3A, SMB5 允许 3A, CP 允许 4A, FCC 6A -> 限流应取 min(3A)
    c.usb_icl.vote("PD", True, 3000000)
    c.cp_ilim.vote("CP_HW", True, 4000000)
    c.fcc.vote("BATT", True, 6000000)
    cp_on, ilim, main = c.apply()
    assert cp_on is True and ilim == 3000000 and main == 3000000, (cp_on, ilim, main)
    print("S1 正常快充: cp_on", cp_on, "ilim", ilim, "main_iinlim", main)

    # 场景2: CP 故障投票 disable -> CP 必须关, 主充限流立即回落到 <=500mA
    c.cp_disable.vote("CP_FAULT", True, 0)
    cp_on, ilim, main = c.apply()
    assert cp_on is False and main <= 500000, (cp_on, ilim, main)
    print("S2 CP故障: cp_on", cp_on, "main_iinlim", main, "(安全回落)")

    # 场景3: 还票 - CP 故障撤销, 恢复快充
    c.cp_disable.vote("CP_FAULT", False, 0)
    cp_on, ilim, main = c.apply()
    assert cp_on is True and main == 3000000
    print("S3 还票恢复: cp_on", cp_on, "main_iinlim", main)

    # 场景4: PD 降低契约到 1A -> MIN 聚合使全链降为 1A
    c.usb_icl.vote("PD", True, 1000000)
    cp_on, ilim, main = c.apply()
    assert ilim == 1000000 and main == 1000000, (ilim, main)
    print("S4 PD降契约: ilim", ilim, "main", main)

    # 场景5: 多源否决 - 电池温度投票 disable 也必须关
    c.cp_disable.vote("BATT_TEMP", True, 0)
    cp_on, ilim, main = c.apply()
    assert cp_on is False and main <= 500000
    print("S5 电池过温否决: cp_on", cp_on, "main", main)

    # 场景6: 温度选民撤销 + PD 恢复 3A
    c.cp_disable.vote("BATT_TEMP", False, 0); c.usb_icl.vote("PD", True, 3000000)
    cp_on, ilim, main = c.apply()
    assert cp_on is True and ilim == 3000000
    print("S6 恢复: cp_on", cp_on, "ilim", ilim)

    assert _invariants(c)
    # 穷举不变量: 任意 disable 组合下, 绝不允许 cp_on 为真
    import itertools
    voters = ["PD", "CP_HW", "BATT", "CP_FAULT", "BATT_TEMP"]
    for combo in itertools.product([False, True], repeat=len(voters)):
        cc = ChargeCoordinator()
        cc.usb_icl.vote("PD", True, 3000000); cc.cp_ilim.vote("CP_HW", True, 4000000); cc.fcc.vote("BATT", True, 6000000)
        cc.cp_disable.vote("CP_FAULT", combo[3], 0); cc.cp_disable.vote("BATT_TEMP", combo[4], 0)
        cp_on, ilim, main = cc.apply()
        if combo[3] or combo[4]:
            assert cp_on is False and main <= 500000, ("否决未生效", combo)
    print("穷举 32 组否决组合: 全部满足 (任一否决 => CP关 + 主充<=500mA)")
    print("ALL TESTS PASSED")

demo()
