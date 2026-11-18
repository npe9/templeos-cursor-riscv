// `_intern IC_*` INTRINSIC PLUMBING: a call to an opt-in name becomes the IC, not a call.
// docs/MULTIARCH.md 3ay. Read by tests/scripts/check_port_intrinsic.sh, which compiles this and
// checks the MAP: an intrinsified call leaves no `__imp_` slot behind, an ordinary one does.
//
// QueInit is the control built into the fixture. KernelB.HH tags it `_intern IC_QUE_INIT` just
// as it tags the port names, but it is NOT on host/parser.c's opt-in list, because the X2a
// ladder reaches it by an ordinary call to a HolyC body in Kernel/KUtilsPortable.HC. If the
// opt-in list were ever dropped in favour of honouring every tag, QueInit's `__imp_` slot would
// vanish from this map and this fixture would say so.
public _intern IC_PORT_IN_U8 U8 PortInU8(I64 port);
public _intern IC_PORT_IN_U16 U16 PortInU16(I64 port);
public _intern IC_PORT_IN_U32 U32 PortInU32(I64 port);
public _intern IC_PORT_OUT_U8 U0 PortOutU8(I64 port, I64 val);
public _intern IC_PORT_OUT_U16 U0 PortOutU16(I64 port, I64 val);
public _intern IC_PORT_OUT_U32 U0 PortOutU32(I64 port, I64 val);
public _intern IC_XCHG_I64 I64 XchgPrimI64(I64 *dst, I64 d);
public _intern IC_LOCK_BTS Bool LBtsPrim(U8 *bit_field, I64 bit);
public _intern IC_LOCK_BTR Bool LBtrPrim(U8 *bit_field, I64 bit);
public _intern IC_LOCK_BTC Bool LBtcPrim(U8 *bit_field, I64 bit);
public _intern IC_GET_FLAGS I64 GetFlagsPrim();
public _intern IC_SET_FLAGS U0 SetFlagsPrim(I64 f);
public _intern IC_INVLPG U0 InvlPgPrim(U8 *a);
public _intern IC_GET_TSC I64 GetTSCPrim();
// A SECOND control of QueInit's kind, for the bit group: Kernel/KernelB.HH declares LBts with
// upstream's own `_intern IC_LBTS`, and that spelling must name nothing on the host -- LBts has
// a HolyC body and the C runtime fills it by name, so it must stay an ordinary call.
public _intern IC_LBTS Bool LBts(U8 *bit_field, I64 bit);
// A THIRD, for the status-word pair: KernelB.HH tags GetRFlags `_intern IC_GET_RFLAGS`.
public _intern IC_GET_RFLAGS I64 GetRFlags();
// A FOURTH, and the sharpest: KernelB.HH tags InvlPg `_intern IC_INVLPG`, which IS in the table,
// so only the opt-in list keeps the kernel's InvlPg an ordinary call to its HolyC body.
public _intern IC_INVLPG U0 InvlPg(U8 *a);
// A FIFTH: KernelB.HH tags GetTSC with upstream's `_intern IC_RDTSC`, which names nothing here.
public _intern IC_RDTSC I64 GetTSC();
public _intern IC_QUE_INIT U0 QueInit(I64 *head);
// THE CONTROL FOR THE OPT-IN LIST ITSELF, and the reason it is not redundant. This name is
// tagged with an IC that IS in host/parser.c's IC_INTRINSIC_NAMES table, but the name is not on
// IC_INTRINSIC_FUNS. It must stay an ordinary call, so IC_PORT_IN_U8 must appear EXACTLY once --
// from PortInU8 below and not from here. Drop the IcIntrinsicFunAllowed() check and this call
// becomes a second IC_PORT_IN_U8, which is what the gate's `== 1` catches. Without this
// declaration that check is untestable: every other tagged name resolves to IC 0 anyway, so the
// list is never consulted and a gate aimed at it passes for the wrong reason.
public _intern IC_PORT_IN_U8 U8 NotOptedInPortRead(I64 port);
U0 PortIntrinsicProbe()
{
  I64 h = 0;
  PortOutU8(0x70, 0x0A);
  PortOutU16(0x70, 0x0A);
  PortOutU32(0x70, 0x0A);
  PortInU8(0x71);
  PortInU16(0x71);
  PortInU32(0x71);
  XchgPrimI64(&h, 5);
  LBtsPrim(&h, 1);
  LBtrPrim(&h, 1);
  LBtcPrim(&h, 1);
  LBts(&h, 1);
  h = GetFlagsPrim();
  SetFlagsPrim(h);
  GetRFlags();
  InvlPgPrim(&h);
  InvlPg(&h);
  h = GetTSCPrim();
  h = GetTSC();
  QueInit(&h);
  NotOptedInPortRead(0x71);
}
