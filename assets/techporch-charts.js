// Chart.js colours from the TechPorch tokens (techporch.css), so the charts follow light/dark/auto in the browser.
// Symfony UX Chart.js fires this event just before it draws; the server-side palette in CarChartService stays as the fallback.
document.addEventListener('chartjs:pre-connect', (event) => {
    const config = event.detail && event.detail.config;
    if (!config) {
        return;
    }
    const css = getComputedStyle(document.documentElement);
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
});
