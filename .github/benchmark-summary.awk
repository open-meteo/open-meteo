# Extract the median column from Swift Benchmark's Markdown comparison.
BEGIN {
    FS = "|"
    print "| Workload | CPU time | Instructions | Allocations | Allocated bytes | Wall time |"
    print "|---|---:|---:|---:|---:|---:|"
}

function emit(    i) {
    if (name == "") return
    printf "| `%s` |", name
    for (i = 1; i <= 5; i++) {
        printf " %s |", (i in change ? change[i] : "—")
        delete change[i]
    }
    print ""
}

/^### .* metrics/ {
    emit()
    name = $0
    sub(/^### /, "", name)
    sub(/ metrics.*/, "", name)
    next
}

$5 ~ /^ *p50 *$/ {
    column = 0
    if ($2 ~ /Time \(total CPU\)/) column = 1
    if ($2 ~ /Instructions/) column = 2
    if ($2 ~ /Malloc \(total\)/) column = 3
    if ($2 ~ /Malloc \(bytes total\)/) column = 4
    if ($2 ~ /Time \(wall clock\)/) column = 5
}

# Benchmark reports positive improvements. Show cost increases as positive instead.
column && $2 ~ /Improvement %/ && $5 ~ /^ *-?[0-9]+ *$/ {
    change[column] = $5 == 0 ? "0%" : sprintf("%+d%%", -$5)
}

END {
    if (name == "") print "No matching workloads to compare."
    else emit()
}
