import React from "react";
import { fireEvent, render, screen } from "@testing-library/react";
import { axe, toHaveNoViolations } from "jest-axe";
import PrecisionFintech, { PrecisionFintechMetric, PrecisionFintechPosition } from "./PrecisionFintech";

expect.extend(toHaveNoViolations);

describe("PrecisionFintech", () => {
  it("renders primary dashboard content with default data", () => {
    render(<PrecisionFintech />);

    expect(screen.getByLabelText("portfolio-headline-value")).toHaveTextContent("$2,847,391");
    expect(screen.getByText("PORTFOLIO OVERVIEW — FEB 24, 2026")).toBeInTheDocument();
    expect(screen.getByText("Positions")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /Deploy Capital/i })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Buy NVDA" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Sell NVDA" })).toBeInTheDocument();
  });

  it("supports tab switching for positions section", () => {
    render(<PrecisionFintech initialTab="overview" />);

    const overviewTab = screen.getByRole("tab", { name: "overview" });
    const historyTab = screen.getByRole("tab", { name: "history" });

    expect(overviewTab.className).toContain("active");
    expect(historyTab.className).not.toContain("active");

    fireEvent.click(historyTab);

    expect(historyTab.className).toContain("active");
    expect(overviewTab.className).not.toContain("active");
  });

  it("exposes accessible tab roles and selected state", () => {
    render(<PrecisionFintech initialTab="overview" />);

    const tablist = screen.getByRole("tablist");
    expect(tablist).toBeInTheDocument();

    const overviewTab = screen.getByRole("tab", { name: "overview" });
    const historyTab = screen.getByRole("tab", { name: "history" });

    expect(overviewTab).toHaveAttribute("aria-selected", "true");
    expect(historyTab).toHaveAttribute("aria-selected", "false");

    const panel = screen.getByRole("tabpanel");
    expect(panel).toBeInTheDocument();
    expect(overviewTab).toHaveAttribute("aria-controls", panel.id);
    expect(panel).toHaveAttribute("aria-labelledby", overviewTab.id);

    fireEvent.click(historyTab);

    expect(historyTab).toHaveAttribute("aria-selected", "true");
    expect(overviewTab).toHaveAttribute("aria-selected", "false");
    expect(screen.getByRole("tabpanel")).toHaveAttribute("aria-labelledby", historyTab.id);
  });

  it("wraps the positions table in a responsive scroll container", () => {
    render(<PrecisionFintech />);

    const table = screen.getByRole("table");
    const wrapper = table.closest("[data-testid='positions-table-scroll']");

    expect(wrapper).not.toBeNull();
    expect(wrapper).toHaveClass("overflow-x-auto");
    expect(wrapper).toHaveAttribute("tabindex", "0");
    expect(wrapper).toHaveAttribute("role", "region");
    expect(wrapper).toHaveAttribute("aria-label");
  });

  it("applies contrast-safe badge color classes for light and dark themes", () => {
    render(<PrecisionFintech />);

    const badges = screen.getAllByTestId("method-badge");
    expect(badges.length).toBeGreaterThan(0);
    badges.forEach((badge) => {
      expect(badge.className).toMatch(/dark:/);
    });

    const statusBadges = screen.getAllByTestId("status-badge");
    expect(statusBadges.length).toBeGreaterThan(0);
    statusBadges.forEach((badge) => {
      expect(badge.className).toMatch(/dark:/);
    });
  });

  it("renders empty-state row when no positions are provided", () => {
    const metrics: PrecisionFintechMetric[] = [
      { label: "Portfolio Value", value: "$1,000", change: "+0.1%", up: true },
    ];

    render(
      <PrecisionFintech
        metrics={metrics}
        positions={[]}
        chartData={[1, 2, 3]}
        headlineValue="$1,000"
        headlineLabel="Demo AUM"
      />
    );

    expect(screen.getByLabelText("portfolio-headline-value")).toHaveTextContent("$1,000");
    expect(screen.getByText("Demo AUM")).toBeInTheDocument();
    expect(screen.getByText("NO ACTIVE POSITIONS")).toBeInTheDocument();
  });

  it("passes accessibility checks", async () => {
    const positions: PrecisionFintechPosition[] = [
      {
        ticker: "USDC",
        name: "USD Coin",
        qty: 1000,
        price: 1,
        change: 0,
        value: 1000,
      },
    ];

    const { container } = render(
      <PrecisionFintech
        positions={positions}
        chartData={[10, 20, 30, 40]}
      />
    );

    const results = await axe(container);
    expect(results).toHaveNoViolations();
  });
});
