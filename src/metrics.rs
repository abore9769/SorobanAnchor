//! Lightweight in-process metrics for host-side anchor operations.
//!
//! Production anchors need operational visibility: success rates, retry
//! volume, failure counts and resource usage. This module provides a small
//! dependency-free metrics layer that the host-side code paths (HTTP
//! requests, retries, webhook delivery) attach to via `*_metered` wrapper
//! functions.
//!
//! # Design
//!
//! * **No external crates.** Counters and gauges are plain `u64` values in
//!   `BTreeMap`s guarded by `RefCell`, mirroring the interior-mutability
//!   pattern already used by webhook delivery. This keeps the crate free of
//!   a metrics-backend dependency; a snapshot can be exported to any backend
//!   by the embedding application.
//! * **Saturating arithmetic.** The workspace builds with
//!   `overflow-checks = true` in release, so all updates saturate instead of
//!   panicking at the counter ceiling.
//! * **Namespacing.** [`MetricsRegistry::with_namespace`] prefixes every
//!   metric name (`<namespace>.<name>`), matching the `metrics_namespace`
//!   field that runtime configs already declare under `monitoring`.
//! * **Bounded name cardinality.** Operation names supplied to the
//!   `*_metered` wrappers and `record_call` are dynamic strings, so the
//!   registry caps the number of distinct names it stores per metric kind
//!   ([`MAX_METRIC_NAMES`]). Updates for names beyond the cap are discarded
//!   and counted in [`names::OVERFLOW_NAMES`] instead of growing storage
//!   without bound.
//!
//! # Example
//!
//! ```
//! use anchorkit::metrics::{names, MetricsRegistry};
//!
//! let metrics = MetricsRegistry::new();
//! metrics.record_call(names::CONTRACT_CALL, true);
//! metrics.record_call(names::CONTRACT_CALL, false);
//!
//! assert_eq!(metrics.counter(&names::calls(names::CONTRACT_CALL)), 2);
//! assert_eq!(metrics.counter(&names::failures(names::CONTRACT_CALL)), 1);
//! ```

#[cfg(feature = "std")]
extern crate std;

use alloc::collections::BTreeMap;
use alloc::format;
use alloc::string::{String, ToString};
use core::cell::RefCell;

// ---------------------------------------------------------------------------
// Cardinality bound
// ---------------------------------------------------------------------------

/// Maximum number of distinct metric names stored per metric kind (counters,
/// gauges, latency summaries).
///
/// Operation names reaching the registry through `record_call` and the
/// `*_metered` wrappers are caller-supplied strings, so without a bound a
/// loop feeding unique names would grow registry storage without limit. Once a
/// kind holds this many names, updates for additional names of that kind are
/// discarded and counted in [`names::OVERFLOW_NAMES`] instead. Names already
/// stored keep updating normally.
pub const MAX_METRIC_NAMES: usize = 1_024;

// ---------------------------------------------------------------------------
// Metric names
// ---------------------------------------------------------------------------

/// Canonical metric names emitted by the built-in `*_metered` wrappers.
///
/// Free functions build per-operation names (`<operation>.calls`,
/// `<operation>.retry.attempts`, ...) so unrelated operations never share a
/// counter.
pub mod names {
    use alloc::format;
    use alloc::string::String;

    /// Total outbound HTTP POSTs started via `post_with_options_metered`.
    pub const HTTP_REQUESTS: &str = "http.requests";
    /// HTTP POSTs that completed with a status below 400.
    pub const HTTP_SUCCESSES: &str = "http.successes";
    /// HTTP POSTs that completed with a status of 400 or above.
    pub const HTTP_ERROR_RESPONSES: &str = "http.error_responses";
    /// HTTP POSTs that failed at the transport layer (no status received).
    pub const HTTP_TRANSPORT_ERRORS: &str = "http.transport_errors";

    /// Webhook delivery operations started via `deliver_webhook_metered`.
    pub const WEBHOOK_DELIVERIES: &str = "webhook.deliveries";
    /// Individual webhook POST attempts (including retries).
    pub const WEBHOOK_ATTEMPTS: &str = "webhook.attempts";
    /// Webhook deliveries that eventually succeeded.
    pub const WEBHOOK_SUCCESSES: &str = "webhook.successes";
    /// Webhook deliveries that exhausted all attempts and failed.
    pub const WEBHOOK_FAILURES: &str = "webhook.failures";
    /// Entries appended to the dead-letter queue.
    pub const WEBHOOK_DLQ_ENTRIES: &str = "webhook.dlq_entries";
    /// Gauge: total entries currently held across all DLQ keys.
    pub const WEBHOOK_DLQ_DEPTH: &str = "webhook.dlq_depth";

    /// Operation name for Soroban contract invocations recorded through
    /// [`super::MetricsRegistry::record_call`].
    pub const CONTRACT_CALL: &str = "contract_call";

    /// Counter incremented for every metric update that was discarded because
    /// its metric name was new and the registry already stored
    /// [`super::MAX_METRIC_NAMES`] names of that kind. Monitoring this counter
    /// shows unbounded dynamic-name growth without paying for it in storage.
    pub const OVERFLOW_NAMES: &str = "metrics.overflow.names";

    /// `<operation>.calls` — total invocations of an operation.
    pub fn calls(operation: &str) -> String {
        format!("{operation}.calls")
    }

    /// `<operation>.successes` — invocations that succeeded.
    pub fn successes(operation: &str) -> String {
        format!("{operation}.successes")
    }

    /// `<operation>.failures` — invocations that failed.
    pub fn failures(operation: &str) -> String {
        format!("{operation}.failures")
    }

    /// `<operation>.retry.attempts` — closure executions inside a retry loop.
    pub fn retry_attempts(operation: &str) -> String {
        format!("{operation}.retry.attempts")
    }

    /// `<operation>.retry.backoffs` — sleeps between attempts (i.e. actual retries).
    pub fn retry_backoffs(operation: &str) -> String {
        format!("{operation}.retry.backoffs")
    }

    /// `<operation>.retry.successes` — retry loops that returned `Ok`.
    pub fn retry_successes(operation: &str) -> String {
        format!("{operation}.retry.successes")
    }

    /// `<operation>.retry.failures` — retry loops that gave up with `Err`.
    pub fn retry_failures(operation: &str) -> String {
        format!("{operation}.retry.failures")
    }
}

// ---------------------------------------------------------------------------
// Latency summary
// ---------------------------------------------------------------------------

/// Aggregated latency observations for one operation.
///
/// Stores count/total/max rather than raw samples so memory stays bounded
/// regardless of call volume.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LatencySummary {
    /// Number of latency observations recorded.
    pub count: u64,
    /// Sum of all observed latencies in milliseconds.
    pub total_ms: u64,
    /// Largest single observed latency in milliseconds.
    pub max_ms: u64,
}

impl LatencySummary {
    /// Mean observed latency in milliseconds (0 when nothing was recorded).
    pub fn avg_ms(&self) -> u64 {
        if self.count == 0 {
            0
        } else {
            self.total_ms / self.count
        }
    }
}

// ---------------------------------------------------------------------------
// Snapshot
// ---------------------------------------------------------------------------

/// Point-in-time copy of every metric held by a [`MetricsRegistry`].
///
/// Storage is bounded: each metric kind holds at most
/// [`MAX_METRIC_NAMES`] names plus the [`names::OVERFLOW_NAMES`] counter, so a
/// snapshot never grows with unbounded dynamic label input.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MetricsSnapshot {
    /// Monotonically increasing event counts, keyed by metric name.
    pub counters: BTreeMap<String, u64>,
    /// Last-written point-in-time values, keyed by metric name.
    pub gauges: BTreeMap<String, u64>,
    /// Aggregated latency observations, keyed by metric name.
    pub latencies: BTreeMap<String, LatencySummary>,
}

// ---------------------------------------------------------------------------
// Registry
// ---------------------------------------------------------------------------

/// In-process registry of counters, gauges and latency summaries.
///
/// Uses `RefCell` interior mutability so instrumentation can happen behind
/// `&self` inside `Fn` closures (the same pattern webhook delivery uses to
/// capture per-attempt state). The registry is intentionally not `Sync`;
/// host-side anchor operations in this crate are single-threaded blocking
/// calls.
#[derive(Debug, Default)]
pub struct MetricsRegistry {
    namespace: Option<String>,
    counters: RefCell<BTreeMap<String, u64>>,
    gauges: RefCell<BTreeMap<String, u64>>,
    latencies: RefCell<BTreeMap<String, LatencySummary>>,
}

impl MetricsRegistry {
    /// Create an empty registry with no namespace prefix.
    pub fn new() -> Self {
        Self::default()
    }

    /// Create an empty registry whose metric names are prefixed with
    /// `<namespace>.` — e.g. `anchorkit.fiat_ramp.http.requests`.
    pub fn with_namespace(namespace: impl Into<String>) -> Self {
        Self {
            namespace: Some(namespace.into()),
            ..Self::default()
        }
    }

    /// The namespace prefix, if one was configured.
    pub fn namespace(&self) -> Option<&str> {
        self.namespace.as_deref()
    }

    fn qualify(&self, name: &str) -> String {
        match &self.namespace {
            Some(ns) => format!("{ns}.{name}"),
            None => name.to_string(),
        }
    }

    /// Count an update that was dropped because its metric name was new and
    /// the owning map was already at [`MAX_METRIC_NAMES`] names.
    fn record_overflow(&self, dropped: u64) {
        let key = self.qualify(names::OVERFLOW_NAMES);
        let mut counters = self.counters.borrow_mut();
        let entry = counters.entry(key).or_insert(0);
        *entry = entry.saturating_add(dropped);
    }

    /// Returns `true` when `map` may record one more distinct `key` without
    /// exceeding [`MAX_METRIC_NAMES`].
    fn admits_new_name<V>(map: &BTreeMap<String, V>, key: &str) -> bool {
        map.contains_key(key) || map.len() < MAX_METRIC_NAMES
    }

    /// Increment the counter `name` by 1.
    pub fn incr(&self, name: &str) {
        self.incr_by(name, 1);
    }

    /// Increment the counter `name` by `delta`, saturating at `u64::MAX`.
    ///
    /// When `name` has not been stored yet and the counter map already holds
    /// [`MAX_METRIC_NAMES`] distinct names, the increment is discarded and
    /// counted in [`names::OVERFLOW_NAMES`] instead.
    pub fn incr_by(&self, name: &str, delta: u64) {
        let key = self.qualify(name);
        let mut counters = self.counters.borrow_mut();
        if !Self::admits_new_name(&counters, &key) {
            drop(counters);
            self.record_overflow(delta);
            return;
        }
        let entry = counters.entry(key).or_insert(0);
        *entry = entry.saturating_add(delta);
    }

    /// Current value of the counter `name` (0 if it was never incremented).
    pub fn counter(&self, name: &str) -> u64 {
        self.counters
            .borrow()
            .get(&self.qualify(name))
            .copied()
            .unwrap_or(0)
    }

    /// Set the gauge `name` to `value`, replacing any previous value.
    ///
    /// When `name` has not been stored yet and the gauge map already holds
    /// [`MAX_METRIC_NAMES`] distinct names, the write is discarded and counted
    /// in [`names::OVERFLOW_NAMES`] instead.
    pub fn set_gauge(&self, name: &str, value: u64) {
        let key = self.qualify(name);
        let mut gauges = self.gauges.borrow_mut();
        if !Self::admits_new_name(&gauges, &key) {
            drop(gauges);
            self.record_overflow(1);
            return;
        }
        gauges.insert(key, value);
    }

    /// Current value of the gauge `name`, or `None` if it was never set.
    pub fn gauge(&self, name: &str) -> Option<u64> {
        self.gauges.borrow().get(&self.qualify(name)).copied()
    }

    /// Record one latency observation (milliseconds) for `name`.
    ///
    /// When `name` has not been stored yet and the latency map already holds
    /// [`MAX_METRIC_NAMES`] distinct names, the observation is discarded and
    /// counted in [`names::OVERFLOW_NAMES`] instead.
    pub fn observe_latency_ms(&self, name: &str, elapsed_ms: u64) {
        let key = self.qualify(name);
        let mut latencies = self.latencies.borrow_mut();
        if !Self::admits_new_name(&latencies, &key) {
            drop(latencies);
            self.record_overflow(1);
            return;
        }
        let summary = latencies.entry(key).or_default();
        summary.count = summary.count.saturating_add(1);
        summary.total_ms = summary.total_ms.saturating_add(elapsed_ms);
        if elapsed_ms > summary.max_ms {
            summary.max_ms = elapsed_ms;
        }
    }

    /// Aggregated latency for `name`, or `None` if nothing was observed.
    pub fn latency(&self, name: &str) -> Option<LatencySummary> {
        self.latencies.borrow().get(&self.qualify(name)).cloned()
    }

    /// Record one invocation of `operation`, bumping `<operation>.calls`
    /// plus `<operation>.successes` or `<operation>.failures`.
    ///
    /// Use [`names::CONTRACT_CALL`] as the operation to count Soroban
    /// contract invocations made by an embedding application.
    pub fn record_call(&self, operation: &str, success: bool) {
        self.incr(&names::calls(operation));
        if success {
            self.incr(&names::successes(operation));
        } else {
            self.incr(&names::failures(operation));
        }
    }

    /// Number of metric updates discarded because their metric name was new
    /// and the owning metric kind already stored [`MAX_METRIC_NAMES`] names.
    /// Reads the [`names::OVERFLOW_NAMES`] counter through the registry's
    /// namespace, so it resolves identically to `counter(names::OVERFLOW_NAMES)`.
    pub fn overflow_names(&self) -> u64 {
        self.counter(names::OVERFLOW_NAMES)
    }

    /// Copy every metric into an owned [`MetricsSnapshot`].
    pub fn snapshot(&self) -> MetricsSnapshot {
        MetricsSnapshot {
            counters: self.counters.borrow().clone(),
            gauges: self.gauges.borrow().clone(),
            latencies: self.latencies.borrow().clone(),
        }
    }
}

// ---------------------------------------------------------------------------
// Runtime-config integration (std only)
// ---------------------------------------------------------------------------

#[cfg(feature = "std")]
impl MetricsRegistry {
    /// Build a registry from the `monitoring` section of a runtime config.
    ///
    /// Returns `Some` only when `enable_metrics` is explicitly `true`
    /// (metrics are opt-in). The registry adopts `metrics_namespace` when
    /// one is configured. Previously these config fields were parsed but
    /// never read by any code path.
    pub fn from_monitoring_config(
        monitoring: Option<&crate::config::MonitoringConfig>,
    ) -> Option<Self> {
        let monitoring = monitoring?;
        if !monitoring.enable_metrics.unwrap_or(false) {
            return None;
        }
        Some(match monitoring.metrics_namespace.as_deref() {
            Some(ns) => Self::with_namespace(ns),
            None => Self::new(),
        })
    }
}

/// Run `f`, recording its wall-clock duration against `name` (std only).
///
/// Returns whatever `f` returns; the latency is recorded whether the inner
/// operation logically succeeded or not.
#[cfg(feature = "std")]
pub fn time_operation<T>(metrics: &MetricsRegistry, name: &str, f: impl FnOnce() -> T) -> T {
    let start = std::time::Instant::now();
    let out = f();
    let elapsed_ms = u64::try_from(start.elapsed().as_millis()).unwrap_or(u64::MAX);
    metrics.observe_latency_ms(name, elapsed_ms);
    out
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::{names, MetricsRegistry, MAX_METRIC_NAMES};

    #[test]
    fn counter_names_past_the_cap_overflow_instead_of_growing() {
        let metrics = MetricsRegistry::new();
        for index in 0..MAX_METRIC_NAMES {
            metrics.incr(&alloc::format!("dyn.op.{index}.calls"));
        }

        // The counter map is full: a new dynamic name is not stored.
        metrics.incr("dyn.op.new.calls");
        assert_eq!(metrics.counter("dyn.op.new.calls"), 0);
        assert_eq!(metrics.overflow_names(), 1);

        // Stored names keep updating and do not count as overflow.
        metrics.incr("dyn.op.0.calls");
        assert_eq!(metrics.counter("dyn.op.0.calls"), 2);
        assert_eq!(metrics.overflow_names(), 1);

        // Storage stays bounded: cap plus the overflow counter itself.
        let snapshot = metrics.snapshot();
        assert!(snapshot.counters.len() <= MAX_METRIC_NAMES + 1);
    }

    #[test]
    fn gauge_names_past_the_cap_overflow_instead_of_growing() {
        let metrics = MetricsRegistry::new();
        for index in 0..MAX_METRIC_NAMES {
            metrics.set_gauge(&alloc::format!("dyn.gauge.{index}"), index as u64);
        }

        metrics.set_gauge("dyn.gauge.new", 1);
        assert_eq!(metrics.gauge("dyn.gauge.new"), None);
        assert_eq!(metrics.overflow_names(), 1);

        metrics.set_gauge("dyn.gauge.0", 99);
        assert_eq!(metrics.gauge("dyn.gauge.0"), Some(99));
        let snapshot = metrics.snapshot();
        assert!(snapshot.gauges.len() <= MAX_METRIC_NAMES);
    }

    #[test]
    fn latency_names_past_the_cap_overflow_instead_of_growing() {
        let metrics = MetricsRegistry::new();
        for index in 0..MAX_METRIC_NAMES {
            metrics.observe_latency_ms(&alloc::format!("dyn.latency.{index}"), 5);
        }

        metrics.observe_latency_ms("dyn.latency.new", 5);
        assert!(metrics.latency("dyn.latency.new").is_none());
        assert_eq!(metrics.overflow_names(), 1);

        metrics.observe_latency_ms("dyn.latency.0", 7);
        let summary = metrics.latency("dyn.latency.0").expect("stored latency");
        assert_eq!(summary.count, 2);
        assert_eq!(summary.max_ms, 7);
        let snapshot = metrics.snapshot();
        assert!(snapshot.latencies.len() <= MAX_METRIC_NAMES);
    }

    #[test]
    fn overflow_counter_is_namespaced_like_other_counters() {
        let metrics = MetricsRegistry::with_namespace("anchorkit.test");
        metrics.set_gauge(names::WEBHOOK_DLQ_DEPTH, 3);
        assert_eq!(metrics.overflow_names(), 0);

        for index in 0..MAX_METRIC_NAMES {
            metrics.incr(&alloc::format!("dyn.ns.{index}.calls"));
        }
        metrics.incr("dyn.ns.new.calls");
        assert_eq!(metrics.overflow_names(), 1);

        let snapshot = metrics.snapshot();
        assert_eq!(
            snapshot
                .counters
                .get("anchorkit.test.metrics.overflow.names"),
            Some(&1)
        );
    }
}
