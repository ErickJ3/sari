/* Every unit refers to a symbol whose name spells its configuration, and
   only the owner defines it: units built with another SR_MAX_ARGS,
   SR_CONSTANTS, tag, debug, pool or Net setting fail to link instead of
   sharing state of another shape. */
#ifndef SR_SINGLE_UNIT
#define SR_JOIN_(a, b) a##_##b
#define SR_JOIN(a, b) SR_JOIN_(a, b)
#ifdef SR_DEBUG
#define SR_CONFIG_DEBUG 1
#else
#define SR_CONFIG_DEBUG 0
#endif
#ifdef SR_POOL_WORDS
#define SR_CONFIG_POOL SR_POOL_WORDS
#else
#define SR_CONFIG_POOL 0
#endif
#ifdef SR_NET
#define SR_CONFIG_NET 1
#else
#define SR_CONFIG_NET 0
#endif
#define SR_CONFIG_SYMBOL                                                       \
  SR_JOIN(SR_JOIN(SR_JOIN(SR_CONFIG, SR_CONFIG_DEBUG), SR_CONFIG_POOL),        \
          SR_CONFIG_NET)
extern const char SR_CONFIG_SYMBOL;
__attribute__((used)) static const char *const sr_config_check =
    &SR_CONFIG_SYMBOL;
#endif
