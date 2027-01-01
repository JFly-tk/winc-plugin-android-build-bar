#!/bin/sh
# Winc 插件「Android 构建调试栏」一键构建脚本（macOS / Linux 版）
#
# 仅依赖系统自带的 POSIX sh 与 awk，不需要安装 PowerShell；
# Windows 使用同目录下的 android-build.ps1（pwsh）。
#
# 用法：
#   sh android-build.sh -ProjectRoot <工程目录> -Action <build|install-launch|clean|force-stop> [-DryRun]
# 变体与可选覆盖项通过环境变量 ANDROID_BAR_* 传入，留空即自动检测：
#   ANDROID_BAR_BUILD_TYPE / ANDROID_BAR_MODULE / ANDROID_BAR_FLAVOR / ANDROID_BAR_PACKAGE / ANDROID_BAR_ACTIVITY
#   -DryRun 只打印解析后的参数与命令，不实际调用 gradlew / adb。
# 运行平台由 Winc 的 ${host:os} 经 ANDROID_BAR_HOST_OS 传入；脱离 Winc 手动运行时用 uname 检测，
# 无法识别时记为 unknown（按通用 POSIX 处理：不猜测系统专属 SDK 目录）。

PROJECT_ROOT=""
ACTION=""
DRY_RUN=0

while [ $# -gt 0 ]; do
  case "$1" in
    -ProjectRoot|-projectRoot|-project-root)
      [ $# -lt 2 ] && { printf '[错误] %s 缺少参数值\n' "$1" >&2; exit 1; }
      PROJECT_ROOT=$2; shift 2 ;;
    -Action|-action)
      [ $# -lt 2 ] && { printf '[错误] %s 缺少参数值\n' "$1" >&2; exit 1; }
      ACTION=$2; shift 2 ;;
    -DryRun|-dryRun|-dry-run) DRY_RUN=1; shift ;;
    -ProjectRoot=*) PROJECT_ROOT=${1#*=}; shift ;;
    -Action=*) ACTION=${1#*=}; shift ;;
    -DryRun=*) DRY_RUN=1; shift ;;
    *) printf '[错误] 未知参数：%s\n' "$1" >&2; exit 1 ;;
  esac
done

# 仅在交互终端启用颜色，重定向到管道/文件时输出纯文本
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RED=$(printf '\033[31m')
  C_GREEN=$(printf '\033[32m')
  C_CYAN=$(printf '\033[36m')
  C_GRAY=$(printf '\033[90m')
  C_OFF=$(printf '\033[0m')
else
  C_RED=""; C_GREEN=""; C_CYAN=""; C_GRAY=""; C_OFF=""
fi

err()  { printf '%s%s%s\n' "$C_RED" "$1" "$C_OFF" >&2; }
ok()   { printf '%s%s%s\n' "$C_GREEN" "$1" "$C_OFF"; }
info() { printf '%s%s%s\n' "$C_CYAN" "$1" "$C_OFF"; }
dim()  { printf '%s%s%s\n' "$C_GRAY" "$1" "$C_OFF"; }

# 当前运行平台：优先采用 Winc 按 ${host:os} 传入的 ANDROID_BAR_HOST_OS；
# 脱离 Winc 手动运行时退回 POSIX uname；无法识别时为 unknown（按通用 POSIX 处理）。
detect_host_os() {
  case "$(printf '%s' "${ANDROID_BAR_HOST_OS:-}" | tr '[:upper:]' '[:lower:]')" in
    macos) printf '%s' macos; return 0 ;;
    linux) printf '%s' linux; return 0 ;;
    windows) printf '%s' windows; return 0 ;;
  esac
  case "$(uname -s 2>/dev/null)" in
    Darwin) printf '%s' macos ;;
    Linux) printf '%s' linux ;;
    *) printf '%s' unknown ;;
  esac
}
host_os=$(detect_host_os)

# 读取环境变量里的设置值到 AVAL：去首尾空白；未展开的 ${input:...} / ${setting:...} 视为未填写
AVAL=""
auto_val() {
  AVAL=${1:-}
  AVAL=${AVAL#"${AVAL%%[![:space:]]*}"}
  AVAL=${AVAL%"${AVAL##*[![:space:]]}"}
  case "$AVAL" in
    '${input:'*'}'|'${setting:'*'}') AVAL="" ;;
  esac
}

# 解析工程配置（settings / 版本目录 / build.gradle(.kts) / AndroidManifest.xml）的 awk 程序
# bash 3.2(macOS /bin/sh)在 $(...) 内解析大段 here-doc 会丢失引号配对,
# 这里改用 here-doc 直接喂给 read 循环,避免命令替换。
AWK_SRC=""
while IFS= read -r _awk_line; do
  AWK_SRC="${AWK_SRC}${_awk_line}
"
done <<'AWK_EOF'
# ===== 基础工具 =====
function trim(s) {
  sub(/^[ \t\r\n]+/, "", s)
  sub(/[ \t\r\n]+$/, "", s)
  return s
}

function read_file(path,   line, s, r) {
  s = ""
  while ((r = (getline line < path)) > 0) s = s line "\n"
  close(path)
  gsub(/\r/, "", s)
  return s
}

# 读取模块的构建脚本：优先 build.gradle，没有内容时读 build.gradle.kts
function read_module_build(root, module,   t) {
  t = read_file(root "/" module "/build.gradle")
  if (t == "") t = read_file(root "/" module "/build.gradle.kts")
  return t
}

# 去掉 Gradle 脚本注释（保留字符串字面量），避免注释里的配置项干扰检测
function strip_comments(s,   out, i, n, c, q, nx) {
  out = ""
  n = length(s)
  i = 1
  q = ""
  while (i <= n) {
    c = substr(s, i, 1)
    if (q != "") {
      out = out c
      if (c == "\\" && i < n) { out = out substr(s, i + 1, 1); i += 2; continue }
      if (c == q) q = ""
      i++
      continue
    }
    if (c == "\"" || c == "'") { q = c; out = out c; i++; continue }
    if (c == "/" && i < n) {
      nx = substr(s, i + 1, 1)
      if (nx == "/") {
        while (i <= n && substr(s, i, 1) != "\n") i++
        continue
      }
      if (nx == "*") {
        i += 2
        while (i + 1 <= n && !(substr(s, i, 1) == "*" && substr(s, i + 1, 1) == "/")) i++
        i += 2
        out = out " "
        continue
      }
    }
    out = out c
    i++
  }
  return out
}

# 读取形如 `key = "value"` / `key("value")` / `key "value"` 的字符串配置，找不到返回空串
function assign_value(s, key,   re, m) {
  re = key "[ \t]*[=(]?[ \t]*[\"'][^\"']*[\"']"
  if (!match(s, re)) return ""
  m = substr(s, RSTART, RLENGTH)
  sub(/^[^"']*["']/, "", m)
  sub(/["']$/, "", m)
  return m
}

# 返回第一个 `Name { ... }` 代码块的内容（不含外层花括号），找不到或括号不配对返回空串
function extract_block(text, name,   re, s, i, n, c, q, depth, start) {
  re = "[^A-Za-z0-9_]" name "[ \t\r\n]*[{]"
  s = " " text
  if (!match(s, re)) return ""
  i = RSTART + RLENGTH
  n = length(s)
  depth = 1
  q = ""
  start = i
  while (i <= n && depth > 0) {
    c = substr(s, i, 1)
    if (q != "") {
      if (c == "\\" && i < n) { i += 2; continue }
      if (c == q) q = ""
      i++
      continue
    }
    if (c == "\"" || c == "'") { q = c; i++; continue }
    if (c == "{") depth++
    else if (c == "}") { depth--; if (depth == 0) break }
    i++
  }
  if (depth != 0) return ""
  return substr(s, start, i - start)
}

# 解析代码块内的直接子块，结果放在 CB_N / CB_HEADER[] / CB_BODY[]
function child_blocks(text,   i, n, boundary, c, q, header, depth, j, d, c2) {
  CB_N = 0
  i = 1
  n = length(text)
  boundary = 1
  q = ""
  while (i <= n) {
    c = substr(text, i, 1)
    if (q != "") {
      if (c == "\\" && i < n) { i += 2; continue }
      if (c == q) q = ""
      i++
      continue
    }
    if (c == "\"" || c == "'") { q = c; i++; continue }
    if (c == "{") {
      header = substr(text, boundary, i - boundary)
      depth = 1
      j = i + 1
      c2 = ""
      while (j <= n && depth > 0) {
        d = substr(text, j, 1)
        if (c2 != "") {
          if (d == "\\" && j < n) { j += 2; continue }
          if (d == c2) c2 = ""
          j++
          continue
        }
        if (d == "\"" || d == "'") { c2 = d; j++; continue }
        if (d == "{") depth++
        else if (d == "}") { depth--; if (depth == 0) break }
        j++
      }
      if (depth != 0) break
      CB_N++
      CB_HEADER[CB_N] = trim(header)
      CB_BODY[CB_N] = substr(text, i + 1, j - i - 1)
      i = j + 1
      boundary = i
      continue
    }
    if (c == "}") { boundary = i + 1; i++; continue }
    i++
  }
}

# 从子块 Header 提取 buildType / productFlavor 名称（兼容 Kotlin DSL create("x") 与 Groovy x { }）
function entry_name(h,   t) {
  h = trim(h)
  if (h == "") return ""
  if (match(h, /(create|register|maybeCreate|named|getByName)[ \t]*\([ \t]*["'][^"']+["']/)) {
    t = substr(h, RSTART, RLENGTH)
    sub(/^[^(]*\([ \t]*["']/, "", t)
    sub(/["']$/, "", t)
    return t
  }
  if (match(h, /[A-Za-z_][A-Za-z0-9_]*$/)) return substr(h, RSTART, RLENGTH)
  return ""
}

# 判断模块构建脚本是否应用了 com.android.application（含版本目录 alias(libs.plugins.xxx) 写法）
function test_app_applied(text, cat,   t, rest2, m, norm) {
  t = " " strip_comments(text)
  if (match(t, /[^A-Za-z0-9_]id[ \t]*[(]?[ \t]*["']com[.]android[.]application["']/)) return 1
  if (match(t, /apply[ \t]+plugin[ \t]*:[ \t]*["']com[.]android[.]application["']/)) return 1
  rest2 = t
  while (match(rest2, /alias[ \t]*\([ \t]*libs[.]plugins[.][A-Za-z0-9_.]+[ \t]*\)/)) {
    m = substr(rest2, RSTART, RLENGTH)
    sub(/^[^(]*\([ \t]*libs[.]plugins[.]/, "", m)
    sub(/[ \t]*\)$/, "", m)
    norm = m
    gsub(/[^A-Za-z0-9]/, "", norm)
    norm = tolower(norm)
    if (norm in cat) {
      if (cat[norm] == "com.android.application") return 1
    }
    rest2 = substr(rest2, RSTART + RLENGTH)
  }
  return 0
}

# 解析 productFlavors 定义（名称、applicationId 覆盖、applicationIdSuffix）
function extract_flavors(text, fname, fapp, fsuf,   body, i, nm, b, v, dup, j, cnt) {
  cnt = 0
  body = extract_block(text, "productFlavors")
  if (body == "") return 0
  child_blocks(body)
  for (i = 1; i <= CB_N; i++) {
    nm = entry_name(CB_HEADER[i])
    if (nm == "") continue
    dup = 0
    for (j = 1; j <= cnt; j++) {
      if (tolower(fname[j]) == tolower(nm)) { dup = 1; break }
    }
    if (dup) continue
    b = strip_comments(CB_BODY[i])
    cnt++
    fname[cnt] = nm
    v = assign_value(b, "applicationIdSuffix")
    fsuf[cnt] = v
    v = assign_value(b, "applicationId")
    fapp[cnt] = v
  }
  return cnt
}

# 将 Flavor 设置解析为 flavor 定义链：支持单个 flavor 名，也支持多维度拼接名（如 freeGlobal）
function resolve_chain(token, fname, cnt, chain,   i, j, n, order, t, rest, matched, nm, depth) {
  for (i = 1; i <= cnt; i++) {
    if (tolower(fname[i]) == tolower(token)) { chain[1] = i; return 1 }
  }
  n = 0
  for (i = 1; i <= cnt; i++) { n++; order[n] = i }
  for (i = 1; i <= n; i++) {
    for (j = i + 1; j <= n; j++) {
      if (length(fname[order[j]]) > length(fname[order[i]])) {
        t = order[i]; order[i] = order[j]; order[j] = t
      }
    }
  }
  rest = token
  depth = 0
  while (length(rest) > 0) {
    matched = 0
    for (i = 1; i <= n; i++) {
      nm = fname[order[i]]
      if (length(nm) > 0 && tolower(substr(rest, 1, length(nm))) == tolower(nm)) { matched = order[i]; break }
    }
    if (matched == 0) return 0
    depth++
    chain[depth] = matched
    rest = substr(rest, length(fname[matched]) + 1)
  }
  return depth
}

# 按 Gradle 变体命名规则拼接 flavor 前缀（首段保持原名，后续段首字母大写）
function join_prefix(chain, n, fname,   i, p, nm) {
  p = ""
  for (i = 1; i <= n; i++) {
    nm = fname[chain[i]]
    if (nm == "") continue
    if (i > 1) nm = toupper(substr(nm, 1, 1)) substr(nm, 2)
    p = p nm
  }
  return p
}

# 计算应用包名：基础包名 + flavor 的 applicationId / applicationIdSuffix + 构建类型的 applicationIdSuffix
function find_package(root, module, clen, chain, btype, text,   base, blk, v, i, j, body, name, want, pkg) {
  base = ""
  blk = extract_block(text, "defaultConfig")
  if (blk != "") {
    v = assign_value(blk, "applicationId")
    if (v != "") base = v
  }
  if (base == "") { v = assign_value(text, "applicationId"); if (v != "") base = v }
  if (base == "") { v = assign_value(text, "namespace"); if (v != "") base = v }
  if (base == "") {
    v = read_file(root "/" module "/src/main/AndroidManifest.xml")
    if (v != "") base = manifest_package(v)
  }
  if (base == "") return ""
  pkg = base
  for (i = 1; i <= clen; i++) {
    j = chain[i]
    if (FLA[j] != "") pkg = FLA[j]
    if (FLS[j] != "") pkg = pkg FLS[j]
  }
  blk = extract_block(text, "buildTypes")
  if (blk != "") {
    child_blocks(blk)
    want = tolower(btype)
    for (i = 1; i <= CB_N; i++) {
      name = entry_name(CB_HEADER[i])
      if (name != "" && tolower(name) == want) {
        body = strip_comments(CB_BODY[i])
        v = assign_value(body, "applicationIdSuffix")
        if (v != "") pkg = pkg v
        break
      }
    }
  }
  return pkg
}

# ===== AndroidManifest.xml 解析 =====
function strip_xml_comments(s,   out, rest, i, j) {
  out = ""
  while (1) {
    i = index(s, "<!--")
    if (i == 0) break
    out = out substr(s, 1, i - 1)
    rest = substr(s, i + 4)
    j = index(rest, "-->")
    if (j == 0) { s = ""; break }
    s = substr(rest, j + 3)
  }
  return out s
}

function manifest_package(xml,   tag, m) {
  if (!match(xml, /<manifest[^>]*>/)) return ""
  tag = substr(xml, RSTART, RLENGTH)
  if (match(tag, /[ \t\r\n]package[ \t]*=[ \t]*["'][^"']*["']/)) {
    m = substr(tag, RSTART, RLENGTH)
    sub(/^.*=[ \t]*["']/, "", m)
    sub(/["']$/, "", m)
    return m
  }
  return ""
}

# 读取标签里本地名为 key 的属性值（兼容 android:name 与 name）
function attr_value(tag, key,   re, m) {
  re = "[ \t\r\n][A-Za-z0-9_:]*" key "[ \t]*=[ \t]*[\"'][^\"']*[\"']"
  if (!match(tag, re)) return ""
  m = substr(tag, RSTART, RLENGTH)
  sub(/^.*=[ \t]*["']/, "", m)
  sub(/["']$/, "", m)
  return m
}

# 在 Manifest 文本里找第一个带 MAIN + LAUNCHER 的 activity / activity-alias
function launcher_in_manifest(xml, pkg,   rest, tagstart, after, gt, starttag, ename, abs, tail, ce, elem, fb, fa, fgt, ftail, fce, filter, name, closing) {
  rest = xml
  while (match(rest, /<(activity|activity-alias)([^A-Za-z0-9_-])/)) {
    tagstart = RSTART
    after = substr(rest, tagstart)
    gt = index(after, ">")
    if (gt == 0) break
    starttag = substr(after, 1, gt)
    abs = tagstart + gt - 1
    if (starttag ~ /\/[ \t\r\n]*>$/) {
      rest = substr(rest, abs + 1)
      continue
    }
    if (substr(starttag, 1, 15) == "<activity-alias") ename = "activity-alias"
    else ename = "activity"
    tail = substr(rest, abs + 1)
    closing = "</" ename ">"
    ce = index(tail, closing)
    if (ce == 0) { rest = tail; continue }
    elem = substr(tail, 1, ce - 1)
    rest = substr(tail, ce + length(closing))
    fb = elem
    while (match(fb, /<intent-filter([ \t\r\n>])/)) {
      fa = substr(fb, RSTART)
      fgt = index(fa, ">")
      if (fgt == 0) break
      ftail = substr(fa, fgt + 1)
      fce = index(ftail, "</intent-filter>")
      if (fce == 0) break
      filter = substr(ftail, 1, fce - 1)
      fb = substr(ftail, fce + length("</intent-filter>"))
      if (filter ~ /<action[^>]*android[.]intent[.]action[.]MAIN/ && filter ~ /<category[^>]*android[.]intent[.]category[.]LAUNCHER/) {
        name = attr_value(starttag, "name")
        if (name == "") continue
        if (substr(name, 1, 1) == ".") return pkg name
        if (index(name, ".") == 0) {
          if (pkg != "") return pkg "." name
          return name
        }
        return name
      }
    }
  }
  return ""
}

# 从 src/main、src/debug 的 Manifest 读取启动 Activity（类名按 namespace 解析）
function find_activity(root, module, fallback_pkg,   dir, bt, ns, subs, k, path, xml, pkg, res) {
  dir = root "/" module
  bt = strip_comments(read_module_build(root, module))
  ns = assign_value(bt, "namespace")
  split("main debug", subs, " ")
  for (k = 1; k <= 2; k++) {
    path = dir "/src/" subs[k] "/AndroidManifest.xml"
    xml = read_file(path)
    if (xml == "") continue
    xml = strip_xml_comments(xml)
    pkg = manifest_package(xml)
    if (pkg == "") {
      if (ns != "") pkg = ns
      else pkg = fallback_pkg
    }
    res = launcher_in_manifest(xml, pkg)
    if (res != "") return res
  }
  return ""
}

BEGIN {
  if (q != "resolve") exit 0

  root = ENVIRON["AR_ROOT"]
  settings = ENVIRON["AR_SETTINGS"]
  catalogs = ENVIRON["AR_CATALOGS"]
  fallback = ENVIRON["AR_FALLBACK"]
  modarg = ENVIRON["AR_MODULE"]
  btype = ENVIRON["AR_BTYPE"]
  ftoken = ENVIRON["AR_FLAVOR"]
  pkgover = ENVIRON["AR_PKGOVER"]

  # 1) settings.gradle(.kts) 中 include 的模块
  names_n = 0
  if (settings != "") {
    clean = strip_comments(read_file(settings))
    rest = "\n" clean
    while (match(rest, /\n[ \t]*[.]?include([ \t]*\()?/)) {
      lead = RLENGTH
      after = substr(rest, RSTART + lead)
      body = ""
      if (substr(rest, RSTART + lead - 1, 1) == "(") {
        cp = index(after, ")")
        if (cp > 0) {
          body = substr(after, 1, cp - 1)
          nextpos = RSTART + lead + cp
        } else {
          nextpos = length(rest) + 1
        }
      } else {
        e = length(after)
        nl = index(after, "\n")
        if (nl > 0 && nl - 1 < e) e = nl - 1
        sc = index(after, ";")
        if (sc > 0 && sc - 1 < e) e = sc - 1
        body = substr(after, 1, e)
        nextpos = RSTART + lead + e
      }
      bb = body
      while (match(bb, /["'][^"']+["']/)) {
        nv = substr(bb, RSTART + 1, RLENGTH - 2)
        bb = substr(bb, RSTART + RLENGTH)
        nv = trim(nv)
        sub(/^:+/, "", nv)
        gsub(/:/, "/", nv)
        if (nv != "" && !(nv in seen)) {
          seen[nv] = 1
          names_n++
          names[names_n] = nv
        }
      }
      if (nextpos > length(rest)) break
      rest = substr(rest, nextpos)
    }
  }

  # settings 解析不到 include 时（如没有 settings 文件），用 shell 列出的子目录兜底
  if (names_n == 0 && fallback != "") {
    nf = split(fallback, fl, "\n")
    for (i = 1; i <= nf; i++) {
      nv = trim(fl[i])
      if (nv != "" && !(nv in seen)) { seen[nv] = 1; names_n++; names[names_n] = nv }
    }
  }

  # 2) 版本目录 gradle/*.versions.toml 的 [plugins] 别名 -> 插件 id
  nc = split(catalogs, cl, "\n")
  for (i = 1; i <= nc; i++) {
    pth = trim(cl[i])
    if (pth == "") continue
    ctext = read_file(pth)
    nl = split(ctext, clines, "\n")
    sec = ""
    for (j = 1; j <= nl; j++) {
      t = trim(clines[j])
      if (t == "" || substr(t, 1, 1) == "#") continue
      if (t ~ /^\[.*\]$/) { sec = trim(substr(t, 2, length(t) - 2)); continue }
      if (sec != "plugins") continue
      eq = index(t, "=")
      if (eq < 2) continue
      key = trim(substr(t, 1, eq - 1))
      gsub(/^["']|["']$/, "", key)
      val = substr(t, eq + 1)
      if (match(val, /id[ \t]*=[ \t]*["'][^"']+["']/)) {
        cid = substr(val, RSTART, RLENGTH)
        sub(/^.*=[ \t]*["']/, "", cid)
        sub(/["']$/, "", cid)
        norm = key
        gsub(/[^A-Za-z0-9]/, "", norm)
        norm = tolower(norm)
        if (norm != "") catmap[norm] = cid
      }
    }
  }

  # 3) 选择模块：显式指定 > 应用了 application 插件的模块 > 带 applicationId 的模块 > 第一个模块
  for (i = 1; i <= names_n; i++) mraw[names[i]] = read_module_build(root, names[i])
  module = ""
  if (modarg != "") {
    module = modarg
    sub(/^:+/, "", module)
    gsub(/\\/, "/", module)
    gsub(/:/, "/", module)
  } else {
    for (i = 1; i <= names_n; i++) {
      t = mraw[names[i]]
      if (t != "" && test_app_applied(t, catmap)) { module = names[i]; break }
    }
    if (module == "") {
      for (i = 1; i <= names_n; i++) {
        t = mraw[names[i]]
        if (t != "" && assign_value(strip_comments(t), "applicationId") != "") { module = names[i]; break }
      }
    }
    if (module == "" && names_n > 0) module = names[1]
  }

  # 4) 解析 flavor、包名、启动 Activity
  mt = ""
  if (module != "") mt = strip_comments(read_module_build(root, module))

  fcount = extract_flavors(mt, FLN, FLA, FLS)
  flist = ""
  for (i = 1; i <= fcount; i++) {
    if (i > 1) flist = flist " / "
    flist = flist FLN[i]
  }
  change_id = 0
  for (i = 1; i <= fcount; i++) {
    if (FLA[i] != "" || FLS[i] != "") change_id = 1
  }

  clen = 0; has_flavor = 0; fprefix = ""; funknown = 0
  if (ftoken != "") {
    clen = resolve_chain(ftoken, FLN, fcount, CH)
    if (fcount > 0 && clen == 0) {
      funknown = 1
    } else {
      has_flavor = 1
      if (clen > 0) fprefix = join_prefix(CH, clen, FLN)
      else fprefix = ftoken
    }
  } else if (fcount == 1) {
    clen = 1
    CH[1] = 1
    has_flavor = 1
    fprefix = FLN[1]
  }

  pkg = ""
  if (module != "") pkg = find_package(root, module, clen, CH, btype, mt)
  act_pkg = pkg
  if (pkgover != "") act_pkg = pkgover
  act = ""
  if (module != "") act = find_activity(root, module, act_pkg)

  print "module=" module
  print "flavor_count=" fcount
  print "flavor_list=" flist
  print "flavor_change_id=" change_id
  print "flavor_unknown=" funknown
  print "flavor_prefix=" fprefix
  print "has_flavor=" has_flavor
  print "pkg=" pkg
  print "activity=" act
  exit 0
}
AWK_EOF

# ---------------------------------------------------------------------------
# 参数解析
# ---------------------------------------------------------------------------

if [ -z "$PROJECT_ROOT" ]; then PROJECT_ROOT=$(pwd); fi
if [ ! -d "$PROJECT_ROOT" ]; then
  err "[错误] 项目根目录不存在：$PROJECT_ROOT"
  exit 1
fi
root=$(cd "$PROJECT_ROOT" 2>/dev/null && pwd)
if [ -z "$root" ]; then
  err "[错误] 项目根目录不存在：$PROJECT_ROOT"
  exit 1
fi
if [ ! -f "$root/gradlew" ]; then
  err "[错误] 项目根目录下找不到 gradlew：$root"
  exit 1
fi
cd "$root" || exit 1

auto_val "$ACTION"; action=$AVAL
if [ -z "$action" ]; then auto_val "${ANDROID_BAR_ACTION:-}"; action=$AVAL; fi
action=$(printf '%s' "$action" | tr '[:upper:]' '[:lower:]')
case "$action" in
  build|install-launch|clean|force-stop) ;;
  *)
    err "[错误] 未知操作: ${action} (应为 build / install-launch / clean / force-stop)"
    exit 1 ;;
esac

auto_val "${ANDROID_BAR_BUILD_TYPE:-}"; btype=$AVAL
if [ -z "$btype" ]; then btype=Debug; fi
case "$(printf '%s' "$btype" | tr '[:upper:]' '[:lower:]')" in
  debug) btype=Debug ;;
  release) btype=Release ;;
  *)
    err "[错误] 不支持的构建类型: ${btype} (仅支持 Debug / Release)"
    exit 1 ;;
esac

auto_val "${ANDROID_BAR_MODULE:-}"; module_arg=$AVAL
if [ -z "$module_arg" ]; then auto_val "${ANDROID_BAR_SETTING_MODULE:-}"; module_arg=$AVAL; fi
auto_val "${ANDROID_BAR_FLAVOR:-}"; flavor_token=$AVAL
if [ -z "$flavor_token" ]; then auto_val "${ANDROID_BAR_SETTING_FLAVOR:-}"; flavor_token=$AVAL; fi
auto_val "${ANDROID_BAR_PACKAGE:-}"; pkg_override=$AVAL
if [ -z "$pkg_override" ]; then auto_val "${ANDROID_BAR_SETTING_PACKAGE:-}"; pkg_override=$AVAL; fi
auto_val "${ANDROID_BAR_ACTIVITY:-}"; activity_override=$AVAL
if [ -z "$activity_override" ]; then auto_val "${ANDROID_BAR_SETTING_ACTIVITY:-}"; activity_override=$AVAL; fi

# 收集 settings / 版本目录 / 兜底模块目录
settings=""
for sf in settings.gradle settings.gradle.kts; do
  if [ -f "$root/$sf" ]; then settings="$root/$sf"; break; fi
done

catalogs=""
if [ -f "$root/gradle/libs.versions.toml" ]; then
  catalogs="$root/gradle/libs.versions.toml"
fi
if [ -d "$root/gradle" ]; then
  for f in "$root"/gradle/*.versions.toml; do
    [ -f "$f" ] || continue
    if [ "$f" = "$root/gradle/libs.versions.toml" ]; then continue; fi
    catalogs="${catalogs}
$f"
  done
fi

fallback=""
for d in "$root"/*/; do
  [ -d "$d" ] || continue
  if [ -f "$d/build.gradle" ] || [ -f "$d/build.gradle.kts" ]; then
    d=${d%/}
    fallback="${fallback}${d##*/}
"
  fi
done

res=$(AR_ROOT="$root" AR_SETTINGS="$settings" AR_CATALOGS="$catalogs" AR_FALLBACK="$fallback" \
      AR_MODULE="$module_arg" AR_BTYPE="$btype" AR_FLAVOR="$flavor_token" AR_PKGOVER="$pkg_override" \
      awk -v q=resolve "$AWK_SRC") || { err "[错误] 解析工程配置失败"; exit 1; }

module=""; flavor_count=0; flavor_list=""; flavor_change_id=0; flavor_unknown=0
flavor_prefix=""; has_flavor=0; pkg_detected=""; activity_detected=""
while IFS= read -r line; do
  case "$line" in
    module=*) module=${line#*=} ;;
    flavor_count=*) flavor_count=${line#*=} ;;
    flavor_list=*) flavor_list=${line#*=} ;;
    flavor_change_id=*) flavor_change_id=${line#*=} ;;
    flavor_unknown=*) flavor_unknown=${line#*=} ;;
    flavor_prefix=*) flavor_prefix=${line#*=} ;;
    has_flavor=*) has_flavor=${line#*=} ;;
    pkg=*) pkg_detected=${line#*=} ;;
    activity=*) activity_detected=${line#*=} ;;
  esac
done <<EOF
$res
EOF

# 已设 Flavor 但工程里找不到定义时拒绝（避免拼出错误的任务名）
if [ "$flavor_unknown" = "1" ]; then
  err "[错误] 未识别的 Flavor: ${flavor_token} (当前工程可选: ${flavor_list})"
  exit 1
fi

# 多个 flavor 且未选时，构建/安装任务名不确定，提示先设置
case "$action" in
  build|install-launch)
    if [ "$flavor_count" -gt 1 ] && [ -z "$flavor_token" ]; then
      if [ "$action" = "build" ]; then verb="构建"; else verb="安装"; fi
      err "[错误] 工程包含多个 product flavor (${flavor_list}), 请在插件设置中填写「Flavor 产品风味」后再执行 ${verb}"
      exit 1
    fi
    ;;
esac

pkg=$pkg_override
if [ -z "$pkg" ]; then pkg=$pkg_detected; fi

# 多个 flavor 且会改变包名、又没有指定 Flavor 时，强停/安装的包名不可靠，直接提示填写
if [ -z "$pkg_override" ] && [ -n "$module" ] && [ "$flavor_count" -gt 1 ] && [ -z "$flavor_token" ] && [ "$flavor_change_id" = "1" ]; then
  case "$action" in
    install-launch|force-stop)
      err "[错误] 工程包含多个 product flavor (${flavor_list}) 且会改变应用包名, 请在插件设置中填写「Flavor 产品风味」"
      exit 1 ;;
  esac
fi

activity=$activity_override
if [ -z "$activity" ]; then activity=$activity_detected; fi

if [ -z "$module" ]; then
  err "[错误] 未检测到 Gradle 模块，请在插件设置中填写「Gradle 模块名」"
  exit 1
fi

task_module=$(printf '%s' "$module" | tr '/' ':')

if [ "$has_flavor" = "1" ]; then
  variant="$flavor_prefix$btype"
  flavor_label="  Flavor=$flavor_prefix"
else
  variant="$btype"
  flavor_label=""
fi
# Gradle 的 assemble/install 任务名会把变体名首字母大写（freeDebug -> assembleFreeDebug / installFreeDebug）
rest_part=${variant#?}
first_raw=${variant%"$rest_part"}
first_char=$(printf '%s' "$first_raw" | tr '[:lower:]' '[:upper:]')
variant_task="$first_char$rest_part"

dim "平台：$host_os  项目目录：$root"
info "构建参数：类型=$btype$flavor_label  模块=$task_module  包名=$pkg  Activity=$activity"

# 在 PATH、ANDROID_HOME / ANDROID_SDK_ROOT、默认 SDK 目录与 local.properties 中查找 adb
local_sdk_dir() {
  [ -f "$root/local.properties" ] || return 0
  awk '
    /^[[:blank:]]*sdk[.]dir[[:blank:]]*=/ {
      v = $0
      sub(/^[[:blank:]]*sdk[.]dir[[:blank:]]*=[[:blank:]]*/, "", v)
      sub(/[[:space:]]+$/, "", v)
      print v
      exit
    }' "$root/local.properties" | head -n 1 | sed -e 's/\\:/:/g' -e 's/\\\\/\\/g'
}

find_adb() {
  _a=$(command -v adb 2>/dev/null) || _a=""
  if [ -n "$_a" ]; then printf '%s\n' "$_a"; return 0; fi
  _dirs=""
  if [ -n "${ANDROID_HOME:-}" ]; then _dirs="${_dirs}${ANDROID_HOME}
"; fi
  if [ -n "${ANDROID_SDK_ROOT:-}" ]; then _dirs="${_dirs}${ANDROID_SDK_ROOT}
"; fi
  # 仅按识别出的平台补默认 SDK 目录；未知平台不猜测，仍使用 PATH / ANDROID_HOME / ANDROID_SDK_ROOT / local.properties
  case "$host_os" in
    macos) _dirs="${_dirs}${HOME:-}/Library/Android/sdk
" ;;
    linux) _dirs="${_dirs}${HOME:-}/Android/Sdk
${HOME:-}/Android/sdk
" ;;
  esac
  _sdk=$(local_sdk_dir)
  if [ -n "$_sdk" ]; then _dirs="${_dirs}${_sdk}
"; fi
  _found=$(printf '%s' "$_dirs" | while IFS= read -r _d; do
      [ -n "$_d" ] || continue
      if [ -f "$_d/platform-tools/adb" ]; then printf '%s\n' "$_d/platform-tools/adb"; break; fi
    done)
  if [ -n "$_found" ]; then printf '%s\n' "$_found"; return 0; fi
  return 1
}

resolve_adb_or_die() {
  ADB_BIN="adb"
  if [ "$DRY_RUN" = "1" ]; then return 0; fi
  ADB_BIN=$(find_adb) || {
    err "[错误] 未找到 adb，请将 Android SDK platform-tools 加入 PATH，或配置 ANDROID_HOME / ANDROID_SDK_ROOT / local.properties 的 sdk.dir"
    return 1
  }
}

# ---------------------------------------------------------------------------
# 执行动作
# ---------------------------------------------------------------------------

if [ "$action" = "build" ]; then
  if [ "$has_flavor" = "1" ]; then
    task=":$task_module:assemble$variant_task"
  else
    task=":$task_module:assemble$btype"
  fi
  ok "▶ 执行：sh ./gradlew $task"
  if [ "$DRY_RUN" = "1" ]; then exit 0; fi
  sh ./gradlew "$task"
  rc=$?
  if [ "$rc" -ne 0 ]; then exit "$rc"; fi
  ok "[完成] 构建成功"
  exit 0
fi

if [ "$action" = "clean" ]; then
  task=":$task_module:clean"
  ok "▶ 执行：sh ./gradlew $task"
  if [ "$DRY_RUN" = "1" ]; then exit 0; fi
  sh ./gradlew "$task"
  rc=$?
  if [ "$rc" -ne 0 ]; then exit "$rc"; fi
  ok "[完成] 清理成功"
  exit 0
fi

if [ "$action" = "install-launch" ]; then
  if [ -z "$pkg" ] || [ -z "$activity" ]; then
    err "[错误] 未检测到应用包名或启动 Activity，请在插件设置中填写包名与 Activity"
    exit 1
  fi
  task=":$task_module:install$variant_task"
  case "$activity" in
    */*) component="$activity" ;;
    *) component="$pkg/$activity" ;;
  esac
  ok "▶ 执行：sh ./gradlew $task"
  if [ "$DRY_RUN" != "1" ]; then
    sh ./gradlew "$task"
    rc=$?
    if [ "$rc" -ne 0 ]; then exit "$rc"; fi
  fi
  if ! resolve_adb_or_die; then exit 1; fi
  ok "▶ 启动：$ADB_BIN shell am start -W -n $component"
  if [ "$DRY_RUN" = "1" ]; then exit 0; fi
  "$ADB_BIN" shell am start -W -n "$component"
  rc=$?
  if [ "$rc" -ne 0 ]; then exit "$rc"; fi
  ok "[完成] 已构建、安装并启动"
  exit 0
fi

if [ "$action" = "force-stop" ]; then
  if [ -z "$pkg" ]; then
    err "[错误] 未检测到应用包名，请在插件设置中填写包名"
    exit 1
  fi
  if ! resolve_adb_or_die; then exit 1; fi
  ok "▶ 执行：$ADB_BIN shell am force-stop $pkg"
  if [ "$DRY_RUN" = "1" ]; then exit 0; fi
  "$ADB_BIN" shell am force-stop "$pkg"
  rc=$?
  if [ "$rc" -ne 0 ]; then exit "$rc"; fi
  ok "[完成] 已强停应用"
  exit 0
fi
