# Extract the median column from Swift Benchmark's Markdown comparison.
BEGIN {
    FS = "|"
    label[1] = "CPU time"
    label[2] = "Instructions"
    label[3] = "Allocations"
    label[4] = "Allocated bytes"
    label[5] = "Wall time"
}

/^### .* metrics/ {
    name = $0
    sub(/^### /, "", name)
    sub(/ metrics.*/, "", name)
    # Timing and diagnostics run separately but share a row in the overview.
    sub(/\.diagnostics$/, "", name)
    if (!(name in seen)) {
        seen[name] = 1
        workload[++rows] = name
    }
    column = 0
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
    available[column] = 1
    change[name, column] = $5 == 0 ? "0%" : sprintf("%+d%%", -$5)
}

END {
    if (!rows) {
        print "No matching workloads to compare."
        exit
    }
    printf "| Workload |"
    separator = "|---|"
    for (i = 1; i <= 5; i++) {
        if (i == 2 && !available[i]) continue
        columns[++count] = i
        printf " %s |", label[i]
        separator = separator "---:|"
    }
    print ""
    print separator
    for (row = 1; row <= rows; row++) {
        printf "| `%s` |", workload[row]
        for (i = 1; i <= count; i++) {
            value = change[workload[row], columns[i]]
            printf " %s |", (value == "" ? "—" : value)
        }
        print ""
    }
}
