# 逐项走 .cbk 文件表（用 od -j，已实测 64 位偏移正确），并用 CBOJ 魔数校验
# 关键判据：只要某项声明的末尾越过文件大小 ⇒ 该项被写了一半 ⇒ 备份截断
# 环境变量 F = 备份文件路径。输出：SIZE/DECLARED 头，随后每项 ROW i o pl dl magic
BEGIN {
  F = ENVIRON["F"]
  cmd = "stat -c %s \"" F "\""; cmd | getline s; close(cmd); size = s + 0
  cmd = "od -A n -t u1 -j 6 -N 4 \"" F "\""; cmd | getline h; close(cmd)
  split(h, b, " ")
  n = b[1] + b[2] * 256 + b[3] * 65536 + b[4] * 16777216
  printf "SIZE=%.0f DECLARED=%d\n", size, n

  o = 10
  for (i = 1; i <= n; i++) {
    if (o + 10 > size) { printf "ROW %d %.0f PAST_EOF_HEADER\n", i, o; break }
    cmd = "od -A n -t u1 -j " o " -N 10 \"" F "\""
    cmd | getline l; close(cmd)
    m = split(l, x, " ")
    if (m < 6) { printf "ROW %d %.0f SHORT_READ\n", i, o; break }
    pl = x[1] + x[2] * 256
    dl = x[3] + x[4] * 256 + x[5] * 65536 + x[6] * 16777216 \
       + x[7] * 4294967296 + x[8] * 281474976710656

    dstart = o + 10 + pl
    mg = "-"
    if (dstart + 4 <= size) {
      cmd = "od -A n -t c -j " dstart " -N 4 \"" F "\""
      cmd | getline g; close(cmd)
      gsub(/[ \t]+/, "", g)
      mg = g
    }
    printf "ROW %d %.0f %d %.0f %s\n", i, o, pl, dl, mg

    if (dstart + dl > size) { printf "OVERRUN i=%d end=%.0f size=%.0f\n", i, dstart + dl, size; break }
    o = dstart + dl
  }
}
