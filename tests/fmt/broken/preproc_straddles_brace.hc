// A `#ifdef`/`#else`/`#endif` whose arms each close the function's brace.
//
// This is the shape of Kernel-side register snapshot code: one function, two whole bodies,
// the directive opened INSIDE the body and closed AFTER the closing brace. HolyC compiles it
// (bootstrap/seed/csr.hc:275-408 is exactly this, twice).
//
// `holyc-riscv --fmt` runs the closing brace, the directive and the next declaration together
// on ONE line, which no longer parses. The exact string is in the .defect file beside this one
// and deliberately NOT repeated here: a fixture that contains its own defect string makes the
// gate pass on the comment, which is how a check comes to assert nothing. See README.md.
U0 A()
{
#ifdef X
  asm {
	NOP
  }
}
#else
  asm {
	NOP
  }
}
#endif

U0 B()
{
  return;
}
