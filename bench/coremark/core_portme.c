/* CoreMark port layer for the takibi-hardware MCU: time from mcycle, output
   on the UART (ours; see core_portme.h). Around CoreMark's own report it
   prints

     coremark: start clock_mhz=M iterations=N
     coremark: cycles=C instret=I
     coremark: done

   C and I cover the timed part only; run.ml (the checker) reads them. */
#include <stdarg.h>
#include "coremark.h"
#include "mcu.h"

#ifdef PERFORMANCE_RUN
#define SEED12 0
#else
#define SEED12 0x3415
#endif
/* volatile: the compiler must not know the seeds (run rules). */
volatile ee_s32 seed1_volatile = SEED12;
volatile ee_s32 seed2_volatile = SEED12;
volatile ee_s32 seed3_volatile = 0x66;
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

static ee_u32 start_cycle, stop_cycle, start_instret, stop_instret;

void start_time(void)
{
#ifdef PLANT_FAULT
  /* Negative control: one wrong input byte, which the CRCs must catch. */
  extern ee_u8 static_memblk[];
  static_memblk[TOTAL_DATA_SIZE - 100] ^= 1;
#endif
  start_instret = csr_read(minstret);
  start_cycle = csr_read(mcycle);
}

void stop_time(void)
{
  stop_cycle = csr_read(mcycle);
  stop_instret = csr_read(minstret);
}

CORE_TICKS get_time(void)
{
  return stop_cycle - start_cycle;
}

secs_ret time_in_secs(CORE_TICKS ticks)
{
  return (secs_ret)ticks / (CLOCK_MHZ * 1000000.0);
}

ee_u32 default_num_contexts = 1;

void portable_init(core_portable *p, int *argc, char *argv[])
{
  (void)argc;
  (void)argv;
  p->portable_id = 1;
  ee_printf("coremark: start clock_mhz=%d iterations=%d\n", CLOCK_MHZ, ITERATIONS);
}

void portable_fini(core_portable *p)
{
  p->portable_id = 0;
  ee_printf("coremark: cycles=%u instret=%u\n", get_time(), stop_instret - start_instret);
  ee_printf("coremark: done\n");
}

/* The conversions core_main.c uses: %d %u %x (with 0 and a width), l, %s,
   %f (six decimals, values below 2^32) and %%. */
static void put(char c)
{
  if (c == '\n')
    uart_putc('\r');
  uart_putc(c);
}

static void put_number(ee_u32 v, ee_u32 radix, int width, char pad)
{
  char buf[32];
  int n = 0;
  do {
    buf[n++] = "0123456789abcdef"[v % radix];
    v /= radix;
  } while (v);
  while (width-- > n)
    put(pad);
  while (n)
    put(buf[--n]);
}

static void put_double(double v)
{
  if (v < 0) {
    put('-');
    v = -v;
  }
  ee_u32 whole = (ee_u32)v;
  ee_u32 micro = (ee_u32)((v - whole) * 1e6 + 0.5);
  if (micro >= 1000000) {
    whole++;
    micro -= 1000000;
  }
  put_number(whole, 10, 0, ' ');
  put('.');
  put_number(micro, 10, 6, '0');
}

int ee_printf(const char *fmt, ...)
{
  va_list ap;
  va_start(ap, fmt);
  for (; *fmt; fmt++) {
    char pad = ' ';
    int width = 0;
    if (*fmt != '%') {
      put(*fmt);
      continue;
    }
    fmt++;
    if (*fmt == '0') {
      pad = '0';
      fmt++;
    }
    while (*fmt >= '0' && *fmt <= '9')
      width = width * 10 + *fmt++ - '0';
    if (*fmt == 'l') /* long is 32 bits here */
      fmt++;
    switch (*fmt) {
    case 'd': {
      ee_s32 v = va_arg(ap, ee_s32);
      if (v < 0)
        put('-');
      put_number(v < 0 ? -(ee_u32)v : (ee_u32)v, 10, width, pad);
      break;
    }
    case 'u':
      put_number(va_arg(ap, ee_u32), 10, width, pad);
      break;
    case 'x':
      put_number(va_arg(ap, ee_u32), 16, width, pad);
      break;
    case 'f':
      put_double(va_arg(ap, double));
      break;
    case 's':
      for (const char *s = va_arg(ap, const char *); *s; s++)
        put(*s);
      break;
    case '%':
      put('%');
      break;
    default: /* a conversion this port lacks: make it visible */
      ee_printf("<bad conversion>");
      va_end(ap);
      return -1;
    }
  }
  va_end(ap);
  return 0;
}
