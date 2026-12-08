# Apply AFTER the STI/CLI change (in tree from 2026-12-07). Adds guest PUSHFD/POPFD (0xBD/0xBE) and
# PAUSE (0xBF). Measured: x_sysops agrees on x86-64 once its ?: and value-position &&/|| rows are
# spelled as if; m68k FlagTrack returns 0x10000 (c3=0) where x86 returns 0x10001. Not committed.
R = '/Users/npe/src/templeos-cursor-riscv/'
def sub(path, old, new, count=1):
    p = R + path
    s = open(p, encoding='latin-1').read()
    assert s.count(old) == count, (path, old[:60], s.count(old))
    s = s.replace(old, new)
    open(p, 'w', encoding='latin-1').write(s)

sub('Compiler/CompilerA.HH',
    '#define IC_LSTI\t\t\t0xBC\n#define IC_ICS_NUM\t\t0xBD\n',
    '#define IC_LSTI\t\t\t0xBC\n'
    '// The host\'s `PUSHFD;` and `POPFD;` statements (IC_PUSHFD/IC_POPFD): park the interrupt-status\n'
    '// word on the machine stack and restore it, planted as PushFdPrim() and PopFdPrim().\n'
    '#define IC_LPUSHFD\t\t0xBD\n#define IC_LPOPFD\t\t0xBE\n#define IC_ICS_NUM\t\t0xBF\n')
sub('Compiler/CInit.HC',
    '"LSTI"}, };',
    '"LSTI"}, {IS_0_ARG, 0, IST_NULL, FALSE, TRUE, 0, 0, 0, "LPUSHFD"}, '
    '{IS_0_ARG, 0, IST_NULL, FALSE, TRUE, 0, 0, 0, "LPOPFD"}, };')
sub('Compiler/OptPass012.HC', '      case IC_LSTI:\n',
    '      case IC_LSTI:\n      case IC_LPUSHFD:\n      case IC_LPOPFD:\n')
sub('Compiler/OptPass3.HC', '\tcase IC_LSTI:\n', '\tcase IC_LSTI:\n\tcase IC_LPUSHFD:\n\tcase IC_LPOPFD:\n')
sub('Compiler/OptPass4.HC', '\tcase IC_LSTI:\n', '\tcase IC_LSTI:\n\tcase IC_LPUSHFD:\n\tcase IC_LPOPFD:\n')
sub('Compiler/BackStk.HC',
    '    case IC_LSTI :\n    BSAIrq(tmpi, TRUE);\n    BSAImm(tmpi, BS_A, 0);\n    break;\n',
    '    case IC_LSTI :\n    BSAIrq(tmpi, TRUE);\n    BSAImm(tmpi, BS_A, 0);\n    break;\n'
    '    case IC_LPUSHFD :\n    BSAGetFlags(tmpi);\n    BSAStore(tmpi, BS_A, MDF_STK, 0, 0);\n    BSAImm(tmpi, BS_A, 0);\n    break;\n'
    '    case IC_LPOPFD :\n    BSALoad(tmpi, BS_A, MDF_STK, 0, 0);\n    BSASetFlags(tmpi);\n    BSAImm(tmpi, BS_A, 0);\n    break;\n')
sub('Compiler/BackStk.HC',
    '    case IC_LSTI :\n    BSSysOp(tmpi, tmpi->ic_code);\n',
    '    case IC_LSTI :\n    case IC_LPUSHFD :\n    case IC_LPOPFD :\n    BSSysOp(tmpi, tmpi->ic_code);\n')
sub('Compiler/BackStk.HC',
    "// mask and unmask interrupts (cli/sti, msr daifset/daifclr #2, ori/andi to SR's IPL).\n",
    "// mask and unmask interrupts (cli/sti, msr daifset/daifclr #2, ori/andi to SR's IPL). PUSHFD\n"
    "// parks the GET word in one machine-stack slot (the arm's STK push, as an IC result is pushed)\n"
    "// and POPFD pops it back through SET: balanced within a statement list, as on the host.\n")
sub('Compiler/StkPubs.HC',
    '  ExePutS("#define STI StiPrim()\\n");\n',
    '  ExePutS("#define STI StiPrim()\\n");\n'
    '  BSInternDecl("public _intern %d U0 PushFdPrim();\\n", IC_LPUSHFD);\n'
    '  BSInternDecl("public _intern %d U0 PopFdPrim();\\n", IC_LPOPFD);\n'
    '  ExePutS("#define PUSHFD PushFdPrim()\\n");\n'
    '  ExePutS("#define POPFD PopFdPrim()\\n");\n')
print('ok')
sub('Compiler/CompilerA.HH',
    '#define IC_LPOPFD\t\t0xBE\n#define IC_ICS_NUM\t\t0xBF\n',
    '#define IC_LPOPFD\t\t0xBE\n'
    '// The host\'s `PAUSE;` statement (IC_PAUSE): a spin hint, planted as PausePrim().\n'
    '#define IC_LPAUSE\t\t0xBF\n#define IC_ICS_NUM\t\t0xC0\n')
sub('Compiler/CInit.HC', '"LPOPFD"}, };',
    '"LPOPFD"}, {IS_0_ARG, 0, IST_NULL, FALSE, TRUE, 0, 0, 0, "LPAUSE"}, };')
sub('Compiler/OptPass012.HC', '      case IC_LPOPFD:\n', '      case IC_LPOPFD:\n      case IC_LPAUSE:\n')
sub('Compiler/OptPass3.HC', '\tcase IC_LPOPFD:\n', '\tcase IC_LPOPFD:\n\tcase IC_LPAUSE:\n')
sub('Compiler/OptPass4.HC', '\tcase IC_LPOPFD:\n', '\tcase IC_LPOPFD:\n\tcase IC_LPAUSE:\n')
sub('Compiler/BackStk.HC',
    '    case IC_LPOPFD :\n    BSALoad(tmpi, BS_A, MDF_STK, 0, 0);\n    BSASetFlags(tmpi);\n    BSAImm(tmpi, BS_A, 0);\n    break;\n',
    '    case IC_LPOPFD :\n    BSALoad(tmpi, BS_A, MDF_STK, 0, 0);\n    BSASetFlags(tmpi);\n    BSAImm(tmpi, BS_A, 0);\n    break;\n'
    '    case IC_LPAUSE :\n    BSAPause(tmpi);\n    BSAImm(tmpi, BS_A, 0);\n    break;\n')
sub('Compiler/BackStk.HC', '    case IC_LPOPFD :\n    BSSysOp(', '    case IC_LPOPFD :\n    case IC_LPAUSE :\n    BSSysOp(')
sub('Compiler/BackStk.HC',
    "// and POPFD pops it back through SET: balanced within a statement list, as on the host.\n",
    "// and POPFD pops it back through SET: balanced within a statement list, as on the host. PAUSE\n"
    "// is the spin hint (pause / yield / nop).\n")
sub('Compiler/BackStk_x86_64.HC', 'U0 BSAIrq(CIntermediateCode *tmpi, Bool on)\n',
    'U0 BSAPause(CIntermediateCode *tmpi)\n{\n  BSB(tmpi, 0xF3); //pause\n  BSB(tmpi, 0x90);\n}\n\n'
    'U0 BSAIrq(CIntermediateCode *tmpi, Bool on)\n')
sub('Compiler/BackStk_arm64.HC', 'U0 BSAIrq(CIntermediateCode *tmpi, Bool on)\n',
    'U0 BSAPause(CIntermediateCode *tmpi)\n{\n  A64W(tmpi, 0xD503203F); //yield\n}\n\n'
    'U0 BSAIrq(CIntermediateCode *tmpi, Bool on)\n')
sub('Compiler/BackStk_m68k.HC', 'U0 BSAIrq(CIntermediateCode *tmpi, Bool on)\n',
    'U0 BSAPause(CIntermediateCode *tmpi)\n{\n  M68W(tmpi, 0x4E71); //nop\n}\n\n'
    'U0 BSAIrq(CIntermediateCode *tmpi, Bool on)\n')
sub('Compiler/StkPubs.HC', '  ExePutS("#define POPFD PopFdPrim()\\n");\n',
    '  ExePutS("#define POPFD PopFdPrim()\\n");\n'
    '  BSInternDecl("public _intern %d U0 PausePrim();\\n", IC_LPAUSE);\n'
    '  ExePutS("#define PAUSE PausePrim()\\n");\n')
