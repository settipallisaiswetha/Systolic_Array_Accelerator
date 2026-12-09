import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")

import matplotlib.pyplot as plt

# -------------------------------------------------
# Configuration
# -------------------------------------------------

ROOT = Path(__file__).resolve().parent.parent

CSV_FILE = ROOT / "results" / "final_benchmark.csv"
OUTPUT_DIR = ROOT / "results" / "plots"

OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

MODES = ["OS", "WS", "IS"]

COLORS = {
    "OS": "#2563EB",
    "WS": "#F59E0B",
    "IS": "#16A34A"
}

WORKLOADS = [
    (8, 8, 8),
    (16, 16, 16),
    (32, 32, 32),
    (16, 32, 8),
    (8, 32, 16),
    (7, 9, 5)
]

LABELS = [
    f"{m}x{k}x{n}"
    for m, k, n in WORKLOADS
]

plt.rcParams.update({
    "font.size": 11,
    "axes.titlesize": 15,
    "axes.labelsize": 12,
    "figure.dpi": 120
})

# -------------------------------------------------
# Read benchmark CSV
# -------------------------------------------------

data = {}

with open(CSV_FILE, encoding="utf-8-sig") as file:

    reader = csv.DictReader(file)

    for row in reader:

        if row["Status"] != "PASS":
            raise RuntimeError("Benchmark failed")

        key = (
            int(row["M"]),
            int(row["K"]),
            int(row["N"]),
            row["Requested_Mode"]
        )

        if key in data:
            raise RuntimeError(f"Duplicate benchmark: {key}")

        data[key] = row

expected = {
    (*workload, mode)
    for workload in WORKLOADS
    for mode in MODES + ["AUTO"]
}

if set(data) != expected:
    raise RuntimeError("Missing or unexpected benchmark rows")

print(f"Loaded {len(data)} benchmark configurations.")

# -------------------------------------------------
# Helper functions
# -------------------------------------------------

def get_values(metric, mode):

    return [
        float(data[(*workload, mode)][metric])
        for workload in WORKLOADS
    ]


def save_plot(fig, filename):

    fig.tight_layout()

    path = OUTPUT_DIR / filename

    fig.savefig(
        path,
        dpi=300,
        bbox_inches="tight"
    )

    plt.close(fig)

    print(f"Saved: {path.name}")


def grouped_bar(metric, title, ylabel,
                filename, log_scale=False):

    fig, ax = plt.subplots(figsize=(12, 6))

    x = list(range(len(WORKLOADS)))

    width = 0.25

    for index, mode in enumerate(MODES):

        values = get_values(metric, mode)

        positions = [
            i + (index - 1) * width
            for i in x
        ]

        bars = ax.bar(
            positions,
            values,
            width=width,
            label=mode,
            color=COLORS[mode]
        )

        labels = [
            f"{v:,.0f}" if v.is_integer()
            else f"{v:.2f}"
            for v in values
        ]

        ax.bar_label(
            bars,
            labels=labels,
            padding=3,
            fontsize=8,
            rotation=90
        )

    ax.set_title(title, fontweight="bold")
    ax.set_xlabel("Matrix workload (M x K x N)")
    ax.set_ylabel(ylabel)

    ax.set_xticks(x)
    ax.set_xticklabels(LABELS)

    if log_scale:
        ax.set_yscale("log")
        ax.set_ylim(
            top=ax.get_ylim()[1] * 2
        )
    else:
        ax.set_ylim(
            0,
            ax.get_ylim()[1] * 1.25
        )

    ax.legend()
    ax.grid(axis="y", alpha=0.25)
    ax.set_axisbelow(True)

    save_plot(fig, filename)

# -------------------------------------------------
# Graph 1: Execution cycles
# -------------------------------------------------

grouped_bar(
    metric="Total_Cycles",
    title="Execution Cycles Across GEMM Dataflows",
    ylabel="Execution Cycles (Log Scale)",
    filename="01_execution_cycles.png",
    log_scale=True
)

# -------------------------------------------------
# Graph 2: Scratchpad traffic
# -------------------------------------------------

grouped_bar(
    metric="Traffic_Bytes",
    title="Scratchpad Memory Traffic Comparison",
    ylabel="Memory Traffic in Bytes (Log Scale)",
    filename="02_memory_traffic.png",
    log_scale=True
)

# -------------------------------------------------
# Graph 3: PE utilization
# -------------------------------------------------

grouped_bar(
    metric="PE_Utilization_Percent",
    title="End-to-End Processing Element Utilization",
    ylabel="PE Utilization (%)",
    filename="03_pe_utilization.png"
)

# -------------------------------------------------
# Graph 4: Performance-memory trade-off
# -------------------------------------------------

fig, axes = plt.subplots(
    2, 3,
    figsize=(15, 9)
)

for ax, workload in zip(axes.flat, WORKLOADS):

    points = {}

    for mode in MODES:

        row = data[(*workload, mode)]

        traffic = int(row["Traffic_Bytes"])
        cycles = int(row["Total_Cycles"])

        ax.scatter(
            traffic,
            cycles,
            s=110,
            color=COLORS[mode],
            label=mode
        )

        points.setdefault(
            (traffic, cycles), []
        ).append(mode)

    for (traffic, cycles), modes in points.items():

        ax.annotate(
            "/".join(modes),
            (traffic, cycles),
            xytext=(5, 8),
            textcoords="offset points",
            fontsize=10
        )

    auto_mode = data[
        (*workload, "AUTO")
    ]["Selected_Mode"]

    m, k, n = workload

    ax.set_title(
        f"{m}x{k}x{n} | AUTO: {auto_mode}"
    )

    ax.set_xlabel("Traffic (bytes)")
    ax.set_ylabel("Cycles")
    ax.margins(x=0.22, y=0.25)
    ax.grid(alpha=0.25)

fig.suptitle(
    "Dataflow Performance vs Memory Traffic",
    fontsize=17,
    fontweight="bold"
)

save_plot(
    fig,
    "04_performance_memory_tradeoff.png"
)

# -------------------------------------------------
# Final summary
# -------------------------------------------------

print()
print("=" * 55)
print("PERFORMANCE VISUALIZATION COMPLETED")
print("=" * 55)
print("Benchmark configurations:", len(data))
print("Graphs generated: 4")
print("Output directory:", OUTPUT_DIR)
print("STATUS: PASS")