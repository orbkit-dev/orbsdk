# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
#
# orbsdk's C library: FreeBSD 11's lib/libc, built from the pinned source (freebsd.lock) against the
# sysroot's headers. The file list is sources.txt, read off FreeBSD's own Makefiles by
# tools/freebsd-extract.py. ORB-18, decision-4, doc-20.
#
#   meson setup <builddir> --cross-file <root>/bin/orbis.ini -Dfreebsd=<checkout>
#
# Driven by scripts/build-libc.sh.

project('orbsdk-libc', 'c',
  version: files('../../VERSION'),
  meson_version: '>= 1.1',
  default_options: ['buildtype=release', 'optimization=2', 'warning_level=0', 'c_std=gnu99',
                    'default_library=static', 'b_staticpic=true'])

fs = import('fs')
# jemalloc's assertions are on without MALLOC_PRODUCTION; they report through malloc_message.
if not get_option('jemalloc_debug')
  add_project_arguments('-DMALLOC_PRODUCTION', language: 'c')
endif
fb = get_option('freebsd')
if not fs.is_dir(fb / 'lib/libc')
  error('no FreeBSD source at ' + fb + '; run scripts/fetch-freebsd.sh')
endif
libc_dir = fb / 'lib/libc'

# lib/libc/Makefile's CFLAGS for amd64, less what belongs to left-out parts: -DNLS (catalogs),
# -DSYMBOL_VERSIONING (a static libc) and the SunRPC flags. -fexceptions is its
# CANCELPOINTS_CFLAGS, so a thread cancelled inside a libc call can unwind through it.
c_args = [
  '-DINET6', '-D__DBINTERFACE_PRIVATE', '-D_ACL_PRIVATE', '-DPOSIX_MISTAKE',
  '-fexceptions',
  '-include', meson.current_source_dir() / 'include/orbsdk_libc.h',
  '-Wno-empty-body', '-Wno-string-plus-int', '-Wno-unused-const-variable',
  '-Wno-tautological-compare', '-Wno-unused-value', '-Wno-parentheses-equality',
  '-Wno-unused-function', '-Wno-enum-conversion', '-Wno-unused-local-typedef',
  '-Wno-address-of-packed-member', '-Wno-switch', '-Wno-switch-enum',
  '-Wno-knr-promoted-parameter', '-Qunused-arguments',
  # FreeBSD 11 was built by clang 10, before these were on by default.
  '-Wno-deprecated-non-prototype', '-Wno-strict-prototypes',
]

# orbsdk's patches to FreeBSD files, one file each: a source is compiled from the patched copy, a
# header is staged where it shadows the pinned one.
patch_prog = find_program('patch')
patched_inc = meson.current_build_dir() / 'patched-include'
jemalloc_inc = 'contrib/jemalloc/include'
patched = {}
header_patches = []
patch_dirs = [meson.current_source_dir() / 'patches']
if meson.get_compiler('c').get_define('__PROSPERO__') != ''
  patch_dirs += meson.current_source_dir() / 'patches/prospero'
endif
if get_option('jemalloc_debug')
  patch_dirs += meson.current_source_dir() / 'patches/debug'
endif
patch_list = []
foreach d : patch_dirs
  patch_list += run_command('sh', '-c', 'ls "$1"/*.patch 2>/dev/null || true', '--', d,
                            check: true).stdout().strip().split('\n')
endforeach
foreach p : patch_list
  if p == ''
    continue
  endif
  target = ''
  foreach l : fs.read(p).split('\n')
    if l.startswith('+++ b/')
      target = l.substring(6)
    endif
  endforeach
  if target.endswith('.h')
    header_patches += p   # staged below, after the tree it patches is copied
  else
    patched += {target: custom_target(fs.name(p),
      input: [fb / target, p], output: fs.name(target),
      command: [patch_prog, '-s', '-o', '@OUTPUT@', '@INPUT0@', '@INPUT1@'])}
  endif
endforeach

# jemalloc's headers include each other by bare name, so the patched one is only reached through a
# copy of the whole tree (patches/stage-headers.sh).
run_command(meson.current_source_dir() / 'patches/stage-headers.sh', fb, patched_inc, jemalloc_inc,
            header_patches, check: true)

# lib/libc/Makefile's -I list, with orbsdk's stand-ins first. Its -I${SRCTOP}/include is left out:
# the public headers are the sysroot's, which are FreeBSD's with orbsdk's patches.
incs = include_directories(
  'include',
  libc_dir / 'include', libc_dir / 'amd64', libc_dir,
  fb / 'contrib/gdtoa', fb / 'contrib/libc-vis', libc_dir / 'resolv', fb / 'lib/libmd',
  fb / 'contrib/tzcode/stdtime', libc_dir / 'stdtime', libc_dir / 'locale',
  patched_inc, fb / 'contrib/jemalloc/include',
  is_system: false)
# lib/libc/Makefile adds these after bsd.lib.mk, for libutil.h and msun's private headers. msun/src
# also holds the public math.h, which must not shadow the sysroot's patched copy: -idirafter.
foreach d : ['lib/libutil', 'lib/msun/amd64', 'lib/msun/x86', 'lib/msun/src']
  c_args += ['-idirafter', fb / d]
endforeach

plain = []
patched_parts = []
gdtoa = []
special = {}
yacc_src = ''
lex_src = ''
foreach l : fs.read('sources.txt').split('\n')
  if l == '' or l.startswith('#')
    continue
  endif
  if patched.has_key(l)
    # A patched copy lives in the build tree; its quoted includes still name its own directory.
    patched_parts += static_library('libc-patched-' + fs.stem(l), patched[l],
      include_directories: [include_directories(fs.parent(fb / l)), incs], c_args: c_args)
  elif l.endswith('.y')
    yacc_src = fb / l
  elif l.endswith('.l')
    lex_src = fb / l
  elif l.startswith('contrib/gdtoa/')
    gdtoa += fb / l          # gdtoa/Makefile.inc: CFLAGS.gdtoa_*+=-fno-strict-aliasing
  elif l == 'contrib/tzcode/stdtime/localtime.c'
    special += {'localtime': [fb / l, ['-fwrapv']]}   # stdtime/Makefile.inc
  else
    plain += fb / l
  endif
endforeach

# The name-service switch parser: net/Makefile.inc runs yacc -p_nsyy and lex -P_nsyy.
bison = find_program('bison', 'yacc')
flex = find_program('flex', 'lex')
nsparser = custom_target('nsparser',
  input: yacc_src, output: ['nsparser.c', 'nsparser.h'],
  command: [bison, '-y', '-d', '-p', '_nsyy', '-o', '@OUTPUT0@', '@INPUT@'])
nslexer = custom_target('nslexer',
  input: lex_src, output: 'nslexer.c',
  command: [flex, '-P_nsyy', '-o', '@OUTPUT@', '@INPUT@'])

parts = [
  static_library('libc-gdtoa', gdtoa, include_directories: incs,
                 c_args: c_args + ['-fno-strict-aliasing']),
  static_library('libc-nss', [nsparser, nslexer], include_directories: incs,
                 c_args: c_args + ['-DYY_BUF_SIZE=1024']),
]
foreach name, s : special
  parts += static_library('libc-' + name, s[0], include_directories: incs, c_args: c_args + s[1])
endforeach

# The syscall bottom: libkernel's exports, reached through sys/syscalls.tab (ORB-56, doc-21).
python = find_program('python3')
stub_names = []
foreach l : fs.read('sys/syscalls.tab').split('\n')
  f = l.split(' ')
  if l != '' and not l.startswith('#') and f.length() >= 2 and (f[1] == 'thunk' or f[1] == 'enosys')
    stub_names += 'sysstub_' + f[0] + '.S'
  endif
endforeach
stubs = []
if stub_names.length() > 0
  stubs = custom_target('libc-sys-stubs',
    input: ['sys/gen-stubs.py', 'sys/syscalls.tab'], output: stub_names,
    command: [python, '@INPUT0@', '@INPUT1@', '@OUTDIR@'])
endif
parts += static_library('libc-sys', [stubs, 'src/interposing_table.c', 'src/orbis_libc_thr.c',
                                     'src/orbis_enosys.c', 'src/orbis_rtld.c'],
                        include_directories: incs, c_args: c_args)

libc = static_library('c', plain, include_directories: incs, c_args: c_args,
                      link_whole: parts + patched_parts, install: true)

# libm: FreeBSD's lib/msun, with its own -I list and flags (lib/msun/Makefile). ORB-57, doc-20.
m_args = ['-ffp-exception-behavior=maytrap', '-Wno-pointer-sign', '-Wno-unknown-pragmas',
          '-Wno-parentheses', '-Wno-deprecated-non-prototype', '-Wno-strict-prototypes',
          '-Wno-empty-body', '-Wno-unused-const-variable', '-Wno-tautological-compare',
          '-Wno-unused-value', '-Wno-parentheses-equality', '-Wno-unused-function',
          '-Qunused-arguments', '-include', meson.current_source_dir() / 'include/orbsdk_libc.h']
# msun/src also holds the public math.h: -idirafter, as for the libc.
foreach d : ['lib/msun/src', 'lib/libc/include', 'lib/libc/amd64']
  m_args += ['-idirafter', fb / d]
endforeach
m_incs = include_directories(fb / 'lib/msun/x86', fb / 'lib/msun/ld80', fb / 'lib/msun/amd64')
m_srcs = []
foreach l : fs.read('msun-sources.txt').split('\n')
  if l != '' and not l.startswith('#')
    m_srcs += fb / l
  endif
endforeach
libm = static_library('m', m_srcs, include_directories: m_incs, c_args: m_args, install: true)

# libstdthreads: FreeBSD's C11 <threads.h> over pthreads (lib/libstdthreads). ORB-58.
#
# FreeBSD keeps it out of libc and so does this, because that is where a port expects to find it:
# -lstdthreads. It is in the sysroot's link by default all the same, for the same reason -lm is — and
# because without it two libraries in one program each grow their own copy of mtx_init. That is not a
# hypothetical: with musl's <threads.h> gone, Mesa compiled src/c11/threads_posix.c and OpenGothic's
# dmusic compiled its own c11threads, and the link failed on fifteen duplicate symbols.
libstdthreads = static_library('stdthreads',
  [fb / 'lib/libstdthreads/call_once.c', fb / 'lib/libstdthreads/cnd.c',
   fb / 'lib/libstdthreads/mtx.c', fb / 'lib/libstdthreads/thrd.c',
   fb / 'lib/libstdthreads/tss.c'],
  include_directories: incs, c_args: c_args, install: true)
