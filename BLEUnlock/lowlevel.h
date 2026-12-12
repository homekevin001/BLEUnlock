#ifndef lowlevel_h
#define lowlevel_h
#include <stdbool.h>
#include <stdint.h>

uint32_t lidStateMessage(void);

void sleepDisplay(void);
void wakeDisplay(void);
int SACLockScreenImmediate(void);

#endif /* lowlevel_h */
