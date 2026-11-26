// KCmpStubs.HC: ISA-neutral bodies for names the guest compiler calls but only Adam or x86
// asm would supply (HashAddAfter, CallExt*, LastFun, MHeapCtrl, the Doc/Ed stand-ins).
// Included by every kernel project that links the compiler (KCmpStubsRV.HC on rv64,
// Kernel_arm64.PRJ). Moved verbatim from KCmpStubsRV.HC; the rv64 image is unchanged.
U0 HashAddAfter(CHash *tmph, CHash *pred, CHashTable *table)
{
  // Insert tmph after pred in the bucket chain (x86 _HASH_ADD_AFTER).
  no_warn table;
  if (!tmph || !pred)
    return;
  tmph->next = pred->next;
  pred->next = tmph;
}

I64 CallExtStr(U8 *name,...)
{
  // Adam extension call — unused on RV kernel smoke; return 0.
  no_warn name;
  return 0;
}

I64 CallExtNum(I64 num,...)
{
  no_warn num;
  return 0;
}

I64 LastFun(I64 argc, I64 *argv)
{
  no_warn argc;
  no_warn argv;
  return 0;
}

CHeapCtrl *MHeapCtrl(U8 *src)
{
  no_warn src;
  if (Fs)
    return Fs->data_heap;
  return NULL;
}
Bool DocUnlock(CDoc *doc);
// real: Kernel/RVDoc.HC (P2)
U8 *Doc2PlainText(CDoc *doc, CDocEntry *doc_e)
{
  no_warn doc;
  no_warn doc_e;
  return NULL;
}

U0 DocBinsValidate(CDoc *doc)
{
  no_warn doc;
}
// DocDel / DocNew / DocLoad / DocPrint / DocPutLine / DocSize / DocWrite / DocSave
// → Kernel/RVDoc.HC (P2 minimal CDoc entry stream)
U0 Ed(U8 *filename = NULL, I64 edf_dof_flags = 0)
{
  no_warn filename;
  no_warn edf_dof_flags;
}

U8 *ArcEntryGet(U8 *src, I64 *_size)
{
  no_warn src;
  if (_size)
    *_size = 0;
  return NULL;
}
