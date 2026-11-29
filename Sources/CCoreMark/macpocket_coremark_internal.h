#ifndef MACPOCKET_COREMARK_INTERNAL_H
#define MACPOCKET_COREMARK_INTERNAL_H

#include <stdarg.h>

/* Appends formatted text to the report of the run in progress; called by ee_printf. */
int macpocket_coremark_append_report(const char *format, va_list arguments);

#endif
