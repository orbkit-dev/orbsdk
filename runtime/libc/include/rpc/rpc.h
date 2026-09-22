/* orbsdk: SunRPC and NIS are not built (ORB-18). FreeBSD's libc includes this header
   unconditionally and uses it only under #ifdef YP. The real one brings in <sys/un.h>, which
   net/getaddrinfo.c relies on, so this one does too. */
#include <sys/un.h>
