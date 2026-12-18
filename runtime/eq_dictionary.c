static V sr_equal_code(V self, V *args) {
  (void)self;
  V r = sr_equal(args[0], args[1]);
  sr_drop(args[0]);
  sr_drop(args[1]);
  return r;
}

SR_DEF sr_closure sr_equal_closure = {SR_STATIC(SR_CLOSURE), sr_equal_code, 2};
SR_DEF sr_dictionary sr_eq_dictionary = {SR_STATIC(SR_CON),
                                         {(V)&sr_equal_closure}};
