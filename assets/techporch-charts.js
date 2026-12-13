// Chart.js colours from the TechPorch tokens (techporch.css), so the charts follow light/dark/auto in the browser.
// Symfony UX Chart.js fires chartjs:pre-connect just before it draws; the server-side palette in CarChartService stays as the
// fallback. "classic" keeps its own palette. When the device theme flips ("auto"), connected charts are recoloured and redrawn.
const connected = new Set();

function paint(config) {
    const root = document.documentElement;
    if (root.getAttribute('data-theme') === 'classic') {
        return;
    }
    const css = getComputedStyle(root);
    const v = (name, fallback) => (css.getPropertyValue(name).trim() || fallback);
    const text = v('--cc-text', '#2c1f1a');
    const grid = v('--cc-border', '#e0d6cc');

    config.options = config.options || {};
    const plugins = (config.options.plugins = config.options.plugins || {});
    plugins.legend = plugins.legend || {};
    plugins.legend.labels = Object.assign({}, plugins.legend.labels, { color: text });
    if (plugins.title) {
        plugins.title.color = text;
    }

    if (config.type === 'bar') {
        const fills = [v('--cc-chart-1', '#0f766e'), v('--cc-chart-2', '#d97706')];
        (config.data.datasets || []).forEach((ds, i) => {
            ds.backgroundColor = fills[i % fills.length];
            ds.borderColor = fills[i % fills.length];
        });
        const scales = (config.options.scales = config.options.scales || {});
        ['x', 'y'].forEach((axis) => {
            scales[axis] = scales[axis] || {};
            scales[axis].ticks = Object.assign({}, scales[axis].ticks, { color: text });
            scales[axis].grid = Object.assign({}, scales[axis].grid, { color: grid });
        });
    }
}

document.addEventListener('chartjs:pre-connect', (event) => {
    if (event.detail && event.detail.config) {
        paint(event.detail.config);
    }
});

// Charts whose canvas has left the page are dropped every time a new one connects, so the set cannot grow past the live charts.
function prune() {
    connected.forEach((chart) => {
        if (!chart.canvas || !chart.canvas.isConnected) {
            connected.delete(chart);
        }
    });
}

document.addEventListener('chartjs:connect', (event) => {
    prune();
    if (event.detail && event.detail.chart) {
        connected.add(event.detail.chart);
    }
});

document.addEventListener('tp:theme', () => {
    prune();
    connected.forEach((chart) => {
        paint(chart.config);
        chart.update();
    });
});
