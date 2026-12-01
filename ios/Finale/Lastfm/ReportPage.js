// Reads a Last.fm listening report page (www.last.fm/user/<name>/listening-report/...) into
// JSON for `WebReport`. The page renders its charts from tables and data attributes in the
// HTML, so everything here comes from the DOM. Run by `LastfmWeb.report` in a hidden web view.
(() => {
    const $ = (selector, root = document) => root.querySelector(selector);
    const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
    const text = (element) => (element ? element.textContent.replace(/\s+/g, ' ').trim() : null) || null;
    const int = (value) => {
        const match = String(value ?? '').replace(/,/g, '').match(/-?\d+/);
        return match ? parseInt(match[0], 10) : null;
    };
    const url = (href) => (href ? new URL(href, location.href).href : null);
    const list = (value) => {
        try {
            return JSON.parse(String(value).replace(/'/g, '"'));
        } catch {
            return null;
        }
    };
    const backgroundImage = (element) => {
        const match = element?.getAttribute('style')?.match(/url\(([^)]+)\)/);
        return match ? match[1].replace(/['"]/g, '') : null;
    };

    // The page may still be arriving, or showing Last.fm's bot check, which reloads it.
    if (document.readyState === 'loading') {
        return JSON.stringify({ status: 'loading' });
    }
    // Monthly and past reports need Last.fm Pro.
    if (!$('.js-scrobble-stats-history-data')) {
        const status = /Report locked/i.test(document.body?.innerText ?? '')
            ? 'locked'
            : $('form[action*="login"]') ? 'login' : 'loading';
        return JSON.stringify({ status });
    }

    /// An up or down arrow and a percentage or difference.
    const change = (element) => {
        if (!element) return null;
        const label = text($('.report-badge-text', element)) ?? text(element);
        if (!label) return null;
        const arrow = $('.report-arrow', element);
        const direction = !arrow ? 'none' : arrow.className.includes('--down') ? 'down' : 'up';
        return { text: label, direction };
    };

    /// The popup for an item, country, or decade.
    const modal = (container) => {
        const root = container && ($('.top-item-modal', container) ?? container);
        if (!root) return null;
        const header = $('.top-item-modal-header', root);
        const subtitle = header ? text($('span', header)) : null;
        let name = text(header);
        if (name && subtitle && name.endsWith(subtitle)) name = name.slice(0, -subtitle.length).trim();
        const chart = $('.top-item-modal-chart', root);
        const links = $$('.top-item-modal-link', root).map((item) => url($('a', item)?.getAttribute('href')));
        const kind = chart?.dataset.itemType ?? root.className.match(/top-item-modal--(artist|album|track)\b/)?.[1] ?? null;
        return {
            kind,
            label: text($('.top-item-modal-label', root)),
            name,
            subtitle,
            image: $('.top-item-modal-image img', root)?.src ?? null,
            stats: $$('.top-item-modal-data-item', root).map((item) => ({
                title: text($('.top-item-modal-data-item-title', item)),
                value: text($('.top-item-modal-data-item-value', item)),
            })),
            user: chart ? list(chart.dataset.userData) : null,
            global: chart ? list(chart.dataset.globalData) : null,
            labels: chart ? list(chart.dataset.months) : null,
            userLabel: chart?.dataset.username ?? null,
            globalLabel: chart?.dataset.globalLabel ?? null,
            pageURL: links[0] ?? null,
            libraryURL: links[1] ?? null,
        };
    };
    const modalFor = (button) => {
        const id = button?.dataset.modalElInner;
        return id ? modal($(id)) : null;
    };

    const chart = $('.report-headline__chart');
    const headline = {
        title: text($('.report-headline-title')),
        total: int(text($('.report-headline-total.visible-xs'))),
        change: change($('.report-headline-meta .report-badge')),
        peak: !!$('.report-headline-meta .badge-container--peak'),
        series: chart?.dataset.seriesName ?? null,
        comparisonSeries: chart?.dataset.seriesNameComparison ?? null,
        bars: $$('.js-scrobble-stats-history-data tbody tr').map((row) => {
            const [label, current, previous] = $$('td', row);
            return {
                label: text(label),
                value: int(text(current)) ?? 0,
                title: current?.dataset.tooltipTitle?.trim() ?? null,
                valueText: current?.dataset.tooltipValue?.trim() ?? null,
                libraryURL: url(current?.dataset.libraryUrl),
                previous: previous ? int(text(previous)) : null,
                previousTitle: previous?.dataset.comparisonTooltipTitle?.trim() ?? null,
                previousValueText: previous?.dataset.comparisonTooltipValue?.trim() ?? null,
                previousLibraryURL: url(previous?.dataset.comparisonLibraryUrl),
            };
        }),
    };

    const overview = ['artist', 'album', 'track'].map((kind) => {
        const card = $(`.top-item-overview--${kind}`);
        const wrap = $(`#listening-report-top-item-wrap-${kind}s`);
        if (!card) return null;
        const items = [$(`#listening-report-top-item-${kind}`), ...$$('.listening-report-secondary-top-item button', wrap ?? document.createElement('div'))]
            .map(modalFor)
            .filter(Boolean);
        return {
            kind,
            count: int(text($('.top-item-overview__scrobbles', card))),
            change: change($('.top-item-overview__change', card)),
            peak: !!$('.top-item-overview__peak .badge-container--peak', card),
            bars: list($('.summary-chart-data', card)?.textContent) ?? [],
            items,
            fullChartURL: url(wrap && $('.dropdown-menu-clickable-item', wrap)?.getAttribute('href')),
        };
    }).filter(Boolean);

    const albumGrid = $$('.album-quilt-grid .album-image').map((cell) => ({
        name: text($('.album-details_album', cell)),
        artist: text($('.album-details_artist', cell)),
        image: $('img', cell)?.src ?? null,
    }));

    const newItems = $$('.top-new-item').map((card) => {
        const footer = card.nextElementSibling?.className.includes('top-new-item--footer') ? card.nextElementSibling : null;
        return {
            title: text($('.top-new-item-type-title', card)),
            percent: text($('.percentage', card)),
            change: change($('.percentage-change', card)),
            item: footer ? modalFor($('[data-open-modal]', footer)) : null,
        };
    }).filter((item) => item.title);

    const facts = $$('.did-you-know-wrapper').map((wrapper) => {
        const content = $('.did-you-know-content', wrapper);
        return {
            text: text(content),
            highlights: content ? $$('a, b, strong', content).map(text).filter(Boolean) : [],
            image: $('.did-you-know-image', wrapper)?.src ?? null,
            item: modalFor($('[data-open-modal]', wrapper)),
        };
    }).filter((fact) => fact.text);

    const weekdayBox = $('#weekly-scrobbles');
    const weekdays = {
        legend: weekdayBox ? $$('.user-dashboard-legend-item', weekdayBox).map(text) : [],
        bars: $$('.js-listening-week-data tbody tr').map((row) => ({
            label: text($('td', row)),
            value: int(row.dataset.listeningWeekScrobbles) ?? 0,
            title: row.dataset.listeningWeekTooltipTitle?.trim() ?? null,
            valueText: row.dataset.listeningWeekTooltip?.trim() ?? null,
            previous: row.dataset.listeningWeekComparison != null ? int(row.dataset.listeningWeekComparison) : null,
            previousTitle: row.dataset.listeningWeekComparisonTooltipTitle?.trim() ?? null,
            previousValueText: row.dataset.listeningWeekComparisonTooltip?.trim() ?? null,
        })),
    };

    const hours = $$('.js-listening-clock-data tbody tr').map((row) => int(text($$('td', row)[1])) ?? 0);

    const tagTable = $('.js-top-tags-over-time-table');
    const tags = {
        labels: tagTable ? $$('thead th', tagTable).slice(1).map(text) : [],
        series: tagTable
            ? $$('tbody tr', tagTable).map((row) => {
                  const [name, ...values] = $$('td', row).map(text);
                  return { name, values: values.map((value) => int(value) ?? 0) };
              })
            : [],
    };

    const countries = $$('.js-artist-map-data tbody tr').map((row) => {
        const artist = $('[data-artist-map-artist]', row);
        return {
            code: row.dataset.artistMapCountryCode,
            name: row.dataset.artistMapCountry,
            rank: int(row.dataset.artistMapRank),
            artist: artist?.dataset.artistMapArtist ?? null,
            image: artist?.dataset.artistMapArtistCover ?? null,
            artistURL: url(artist?.dataset.artistMapArtistUrl),
            scrobbles: int($('[data-artist-map-scrobbles]', row)?.dataset.artistMapScrobbles) ?? 0,
        };
    });

    const decades = $$('.js-music-decade-data tbody tr').map((row) => {
        const cells = $$('td', row);
        return {
            name: text(cells[0]),
            scrobbles: int(text(cells[1])) ?? 0,
            isTop: text(cells[4]) === 'true',
            // The popup is inside the table row in the HTML, so the parser moves it out of the table.
            item: modal(document.getElementById(`decade-${cells[0]?.dataset.decade}`)),
        };
    });

    const fingerprint = $$('.js-fingerprint-data tbody tr').map((row) => {
        const cells = $$('td', row).map(text);
        return { category: cells[0], explanation: cells[1], user: int(cells[2]) ?? 0, global: int(cells[3]) ?? 0, valueText: cells[4] };
    });

    const ratioChart = $('[data-require="charts/music-ratio"]');
    const ratio = ratioChart
        ? {
              tracks: int(ratioChart.dataset.tracks) ?? 0,
              albums: int(ratioChart.dataset.albums) ?? 0,
              artists: int(ratioChart.dataset.artists) ?? 0,
              comparisons: $$('.music-ratio--details .item').map((item) => text($('.comparison', item))),
          }
        : null;

    const quickFacts = $$('.report-box-container--quick-fact').map((box) => ({
        title: text($('.quick-fact-title', box)),
        peak: !!$('.badge-container--peak', box),
        value: text($('.quick-fact-data-value', box)),
        detail: text($('.quick-fact-data-detail', box)),
        change: change($('.report-badge', box)),
        comparison: text($('.quick-fact-comparison-text', box)),
        url: url($('a', box)?.getAttribute('href')),
    }));

    const leaderboards = $$('.report-box-container--scrobble-leaderboard, .report-box-container--discovery-leaderboard').map((box) => {
        const rank = $('.community-entry__rank', box);
        return {
            title: text($('.report-box-title', box)),
            rank: text($('.header-metadata-display', box)),
            comparison: text($('.listening-report-highlight-comparison', box)),
            direction: !rank ? 'none' : rank.className.includes('__down') ? 'down' : rank.className.includes('__up') ? 'up' : 'none',
            entries: $$('.scrollable-section .community-entry', box).map((entry) => ({
                username: text($('.community-entry__username', entry)),
                value: text($('.community-entry__scrobbles', entry)),
                avatar: $('.community-entry__avatar-image', entry)?.src ?? null,
                image: backgroundImage($('.community-entry__artist-image', entry)),
                rank: int(text($('.community-entry__ordinal', entry))),
                caption: text($('.community-entry__artist-label', entry)),
                artist: text($('.community-entry__artist-name', entry)),
            })).filter((entry) => entry.username),
        };
    });

    return JSON.stringify({
        status: 'ok',
        headline, overview, albumGrid, newItems, facts, weekdays, hours, tags,
        countries, decades, fingerprint, ratio, quickFacts, leaderboards,
    });
})();
