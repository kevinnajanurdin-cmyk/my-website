#Requires -Version 5.1
# ============================================================================
#  build-theme.ps1  -  Ziller WordPress theme builder
#
#  Compiles the ziller-site static source into ../ziller-theme.zip, ready to
#  upload via WP admin (Appearance > Themes > Add New Theme > Upload Theme >
#  "Replace current with uploaded").
#
#  RUN:   powershell -ExecutionPolicy Bypass -File .\build-theme.ps1
#         (or invoke the /build-ziller-theme skill in Claude Code)
#
#  EDIT THE SOURCE ONLY: ziller-site/*.html, styles.css, script.js, assets/,
#  or the transforms further down this file. Never hand-edit the generated
#  theme. Content (posts, fund data, subscribe) is managed in WordPress and
#  needs no rebuild.
# ============================================================================
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)   # no BOM (critical for generated PHP)

# Paths are relative to THIS script, so the build works in any session/machine.
$src       = $PSScriptRoot
$buildRoot = Join-Path ([System.IO.Path]::GetTempPath()) 'ziller-theme-build'
$theme     = Join-Path $buildRoot 'ziller'
# Output the zip to the OneDrive Desktop (per user preference). OneDrive Files On-Demand
# can otherwise turn an idle Desktop copy into a cloud PLACEHOLDER, and uploading a
# not-yet-hydrated placeholder sends WordPress a truncated archive -> bogus "missing
# style.css". To prevent that, the freshly built zip is PINNED ("always keep on this
# device") right after it is written (see below), so it stays fully local. See STATUS.md.
$zip       = Join-Path (Split-Path $src -Parent) 'ziller-theme.zip'

# --- Validate the source before building ------------------------------------
$required = @('index.html','approach.html','team.html','invest.html','fund.html','insights.html','founder-led-advantage.html','styles.css','script.js','founder-chart.js','assets')
$missing  = @($required | Where-Object { -not (Test-Path (Join-Path $src $_)) })
if ($missing.Count -gt 0) {
  Write-Host ("BUILD FAILED: missing source in '{0}': {1}" -f $src, ($missing -join ', '))
  Write-Host "Run this script from inside the ziller-site folder."
  exit 1
}

# Fresh build dir
if (Test-Path $buildRoot) { Remove-Item $buildRoot -Recurse -Force }
New-Item -ItemType Directory -Force $theme | Out-Null

$html = [System.IO.File]::ReadAllText((Join-Path $src "index.html"))
$T = '<?php echo get_template_directory_uri(); ?>'

# Rewrite HTML-referenced asset paths to the theme directory — both quote styles
# (inline style="--img:url('assets/…')" uses single quotes, like the sub-pages)
$html = $html.Replace('"assets/', '"' + $T + '/assets/')
$html = $html.Replace("'assets/", "'" + $T + '/assets/')

# styles.css is enqueued via functions.php; scripts too
$html = $html.Replace('<link rel="stylesheet" href="styles.css" />', '')
$html = $html.Replace('<script src="script.js" defer></script>', '')
$html = $html.Replace('<script src="founder-chart.js" defer></script>', '')
$html = $html.Replace('<script src="prefetch.js" defer></script>', '')

# Dynamic body class (functions.php adds page-home on the front page)
$html = $html.Replace('<body class="page-home">', '<body <?php body_class(); ?>>')

# Internal links -> WordPress permalink form (these pages get created later)
$html = $html.Replace('"approach.html"','"/investment-philosophy-and-process/"')
$html = $html.Replace('"team.html"','"/people/"')
$html = $html.Replace('"insights.html"','"/insights/"')
$html = $html.Replace('"invest.html"','"/invest-with-us/"')
$html = $html.Replace('"fund.html"','"/ziller-global-fund/"')

$html = $html.Replace('"disclaimer.html', '"/disclaimer/')   # also catches disclaimer.html#zenith-rating
$html = $html.Replace('href="#contact"','href="/contact/"')   # Contact nav/footer -> dedicated page
$html = $html.Replace('"contact.html"','"/contact/"')
$html = $html.Replace('"peter-beck-rocket-lab.html"','"/peter-beck-rocket-lab/"')
$html = $html.Replace('"the-founders-advantage.html"','"/the-founders-advantage/"')
$html = $html.Replace('"catl.html"','"/catl/"')

# WP hooks
$html = $html.Replace('</head>', "<?php wp_head(); ?>`r`n</head>")
$html = $html.Replace('</body>', "<?php wp_footer(); ?>`r`n</body>")

# Let WP / Rank Math own the title + description
$html = $html -replace '\s*<title>.*?</title>', ''
$html = $html -replace '\s*<meta name="description"[^>]*>', ''

# Home Insights teaser: swap the 3 hardcoded accordion tiles for the 3 latest
# Articles posts. Mirrors the archive card logic: kicker = the SUB-category
# (Founder in Focus / Thought Piece / …), image = featured image, first (newest)
# post gets --lead (the open panel + pulsing dot). The .insights-stack div holds
# only <a>/<span> children, so the lazy .*?</div> match ends at its own close tag.
$homeInsStack = @'
<div class="insights-stack">
<?php
        $home_cat  = get_term_by( 'slug', 'articles', 'category' );   // home teaser = Articles only (not Media / Videos & Webinars)
        $home_args = array( 'post_type' => 'post', 'post_status' => 'publish', 'posts_per_page' => 3, 'ignore_sticky_posts' => true );
        if ( $home_cat ) { $home_args['cat'] = (int) $home_cat->term_id; }
        $home_q = new WP_Query( $home_args );
        if ( $home_q->have_posts() ) : while ( $home_q->have_posts() ) : $home_q->the_post();
          // Kicker prefers the SUB-category (Founder in Focus / Thought Piece / …)
          $home_sub = null; $home_top = null;
          foreach ( get_the_category() as $home_cc ) {
            if ( $home_cc->parent ) { if ( ! $home_sub ) { $home_sub = $home_cc; } }
            else { if ( ! $home_top ) { $home_top = $home_cc; } }
          }
          $home_kick = $home_sub ? $home_sub : $home_top;
          $home_img  = get_the_post_thumbnail_url( get_the_ID(), 'large' );
          $home_lead = ( 0 === $home_q->current_post );
        ?>
          <a class="insight-tile<?php echo $home_lead ? ' insight-tile--lead' : ''; ?>" href="<?php the_permalink(); ?>"<?php if ( $home_img ) echo " style=\"--img:url('" . esc_url( $home_img ) . "')\""; ?>>
            <span class="insight-kicker"><span class="insight-kicker-dot"></span><span class="insight-kicker-label"><?php echo esc_html( $home_kick ? $home_kick->name : 'Insight' ); ?></span></span>
            <span class="insight-when"><?php echo esc_html( get_the_date( 'M Y' ) ); ?></span>
            <span class="insight-tile-cap">
              <span class="insight-title"><?php the_title(); ?></span>
            </span>
          </a>
        <?php endwhile; wp_reset_postdata(); endif; ?>
        </div>
'@
$html = [regex]::Replace($html, '(?s)<div class="insights-stack">.*?</div>', { param($m) $homeInsStack.Trim() })

# Home performance figures -> Customizer-editable (Appearance > Customize >
# "Ziller - Home Figures"), so month-end updates need no theme rebuild. The current
# values become the defaults. 19.7 is the animated counter's data-count target;
# 21.7 / 105.2 are static text in the "odd" stat cards.
$figReturnPa = @'
data-count="<?php echo esc_attr( get_theme_mod( 'ziller_return_pa', '19.7' ) ); ?>"
'@
$figOutperf = @'
<span class="odd-figure"><?php echo esc_html( get_theme_mod( 'ziller_outperformance', '21.7' ) ); ?><span class="odd-unit">%</span></span>
'@
$figReturnIncep = @'
<span class="odd-figure"><?php echo esc_html( get_theme_mod( 'ziller_return_incep', '105.2' ) ); ?><span class="odd-unit">%</span></span>
'@
$html = $html.Replace('data-count="19.7"', $figReturnPa.Trim())
$html = $html.Replace('<span class="odd-figure">21.7<span class="odd-unit">%</span></span>', $figOutperf.Trim())
$html = $html.Replace('<span class="odd-figure">105.2<span class="odd-unit">%</span></span>', $figReturnIncep.Trim())

# ── Split into header / front-page / footer ─────────────────────────────
$hEnd   = $html.IndexOf('</header>') + '</header>'.Length
$fStart = $html.IndexOf('<footer class="site-footer">')
$header = $html.Substring(0, $hEnd)
$main   = $html.Substring($hEnd, $fStart - $hEnd)
$footer = $html.Substring($fStart)
$front  = "<?php get_header(); ?>`r`n" + $main + "`r`n<?php get_footer(); ?>`r`n"

[System.IO.File]::WriteAllText((Join-Path $theme "header.php"),     $header, $utf8)
[System.IO.File]::WriteAllText((Join-Path $theme "front-page.php"), $front,  $utf8)
[System.IO.File]::WriteAllText((Join-Path $theme "footer.php"),     $footer, $utf8)

# ── Sub-pages: each is a SELF-CONTAINED page-{slug}.php (own nav/footer/
#    inline animation script). WP auto-uses page-{slug}.php for a Page whose
#    slug matches. ──────────────────────────────────────────────────────
# Old-site slug map: the new design serves on the EXISTING (old) page slugs so the
# other admins keep their same pages/URLs. Body class stays page-{source} (CSS hook);
# only the output template filename uses the old WP slug.
# (careers is NOT a standalone page: it lives as the accordion at the bottom of the
# Team page. Trash the old WP "Careers" page at cutover so /careers/ doesn't fall
# back to index.php with the stale WPBakery content.)
# founder-led-advantage -> the EXISTING WP page "The Founder-led Advantage".
# Its slug is assumed to be the WordPress default for that title. If the live page
# actually sits on a different slug, change the value here and rebuild — otherwise
# WP silently keeps serving the old WPBakery content. The template also declares a
# "Template Name", so it can be picked by hand under Page > Page Attributes as a
# fallback if the slug ever moves.
$ziller_wpslug = @{ 'approach' = 'investment-philosophy-and-process'; 'team' = 'people'; 'invest' = 'invest-with-us'; 'contact' = 'contact'; 'disclaimer' = 'disclaimer'; 'subscribe' = 'subscribe'; 'founder-led-advantage' = 'global-fund-active-etf' }
foreach ($slug in @('approach','team','invest','contact','disclaimer','subscribe','founder-led-advantage')) {
	$p = [System.IO.File]::ReadAllText((Join-Path $src "$slug.html"))
	$cls = "page-$slug"

	# Asset paths — cover markup + inline-script quote styles
	$p = $p.Replace('"assets/', '"' + $T + '/assets/')
	$p = $p.Replace("'assets/", "'" + $T + '/assets/')
	$p = $p.Replace('`assets/', '`' + $T + '/assets/')

	# Internal links -> WordPress permalinks (index.html and index.html#anchor
	# both collapse correctly: "index.html" -> "/", "index.html#fund" -> "/#fund")
	$p = $p.Replace('index.html#contact', '/contact/')
	$p = $p.Replace('"contact.html"','"/contact/"')
	$p = $p.Replace('index.html', '/')
	$p = $p.Replace('"approach.html"','"/investment-philosophy-and-process/"')
	$p = $p.Replace('"team.html"','"/people/"')
	$p = $p.Replace('"insights.html"','"/insights/"')
	$p = $p.Replace('"invest.html"','"/invest-with-us/"')
	$p = $p.Replace('"fund.html"','"/ziller-global-fund/"')

	$p = $p.Replace('"disclaimer.html', '"/disclaimer/')   # also catches disclaimer.html#zenith-rating
	$p = $p.Replace('"peter-beck-rocket-lab.html"','"/peter-beck-rocket-lab/"')
	$p = $p.Replace('"the-founders-advantage.html"','"/the-founders-advantage/"')
	$p = $p.Replace('"catl.html"','"/catl/"')
	$p = $p.Replace('"subscribe.html"','"/subscribe/"')
	$p = $p.Replace('"founder-led-advantage.html"','"/global-fund-active-etf/"')

	# styles.css enqueued globally; prefetch dropped
	$p = $p.Replace('<link rel="stylesheet" href="styles.css" />', '')
	$p = $p.Replace('<script src="prefetch.js" defer></script>', '')

	# Sub-pages carry their own scripts, so point the shared chart module at the
	# theme directory rather than a page-relative URL.
	$p = $p.Replace('<script src="founder-chart.js" defer></script>',
		'<script src="' + $T + '/founder-chart.js" defer></script>')

	# Founder-led Advantage video. The source ships pointing at the file that is
	# already live (uat.zillerfm.com/.../file2.mp4). Prefer a Media Library copy
	# when one is uploaded as "founder-led-advantage.mp4", so the page can be moved
	# off the staging host without another theme build.
	$p = $p.Replace('src="https://www.zillerfm.com/wp-content/uploads/file2.mp4"',
		'src="<?php $zv = ziller_advantage_video_url(); echo esc_url( $zv ? $zv : ''https://www.zillerfm.com/wp-content/uploads/file2.mp4'' ); ?>"')

	# Body class via WP (keeps admin bar working, preserves page-xxx)
	$p = $p.Replace("<body class=""$cls"">", "<body <?php body_class('$cls'); ?>>")

	# WP hooks
	$p = $p.Replace('</head>', "<?php wp_head(); ?>`r`n</head>")
	$p = $p.Replace('</body>', "<?php wp_footer(); ?>`r`n</body>")

	# Let WP / Rank Math own title + description
	$p = $p -replace '\s*<title>.*?</title>', ''
	$p = $p -replace '\s*<meta name="description"[^>]*>', ''

	# Declare a Template Name on the Advantage page so it can also be selected by
	# hand (Page > Page Attributes > Template) if the live slug is not the one
	# assumed in $ziller_wpslug above.
	if ($slug -eq 'founder-led-advantage') {
		$p = "<?php /* Template Name: Founder-led Advantage (landing) */ ?>`r`n" + $p
	}

	[System.IO.File]::WriteAllText((Join-Path $theme "page-$($ziller_wpslug[$slug]).php"), $p, $utf8)
}

# ── Quarterly Performance Update -> page-quarterly-performance-update.php. Read from
#    quarterly-performance-update.html (static Vimeo embed) and rewire the video to the
#    Customizer field, same as the Fund page, so one paste in "Ziller - Quarterly
#    Update" updates both. ─────────────────────────────────────────────────────────
$qu = [System.IO.File]::ReadAllText((Join-Path $src "quarterly-performance-update.html"))
$qu = $qu.Replace('"assets/', '"' + $T + '/assets/')
$qu = $qu.Replace("'assets/", "'" + $T + '/assets/')
$qu = $qu.Replace('`assets/', '`' + $T + '/assets/')
$qu = $qu.Replace('index.html#contact', '/contact/')
$qu = $qu.Replace('"contact.html"','"/contact/"')
$qu = $qu.Replace('index.html', '/')
$qu = $qu.Replace('"approach.html"','"/investment-philosophy-and-process/"')
$qu = $qu.Replace('"team.html"','"/people/"')
$qu = $qu.Replace('"insights.html"','"/insights/"')
$qu = $qu.Replace('"invest.html"','"/invest-with-us/"')
$qu = $qu.Replace('"fund.html"','"/ziller-global-fund/"')

$qu = $qu.Replace('"disclaimer.html', '"/disclaimer/')   # also catches disclaimer.html#zenith-rating
$qu = $qu.Replace('player.vimeo.com/video/1181798546?', 'player.vimeo.com/video/<?php echo esc_attr( ziller_vimeo_id( ''1181798546'' ) ); ?>?')
$qu = $qu.Replace('<link rel="stylesheet" href="styles.css" />', '')
$qu = $qu.Replace('<script src="prefetch.js" defer></script>', '')
$qu = $qu.Replace('<body class="page-quarterly">', "<body <?php body_class('page-quarterly'); ?>>")
$qu = $qu.Replace('</head>', "<?php wp_head(); ?>`r`n</head>")
$qu = $qu.Replace('</body>', "<?php wp_footer(); ?>`r`n</body>")
$qu = $qu -replace '\s*<title>.*?</title>', ''
$qu = $qu -replace '\s*<meta name="description"[^>]*>', ''
[System.IO.File]::WriteAllText((Join-Path $theme "page-quarterly-performance-update.php"), $qu, $utf8)

# ── Standalone articles -> page-{slug}.php. Long-form pieces with their own
#    charts and layout (no WP editor content, no theme chrome on top). Each one is
#    a self-contained .html in the source; on WordPress create an EMPTY Page with
#    the same slug (or a Post with that slug, which also lists it on /insights/)
#    and WP picks the template automatically. Add new ones to the
#    list below. ─────────────────────────────────────────────────────────────────
foreach ($art in @('jensen-huang-returns-to-nvidia', 'anthropic', 'coinbase', 'fortinet', 'money-forward', 'spacex', 'portfolio-holding-in-focus-lumine-group', 'portfolio-holding-in-focus-contemporary-amperex-technology-co-catl', 'jensen-huang', 'peter-beck-rocket-lab', 'sam-hupert-pro-medicus', 'portfolio-founder-in-focus-marcos-galperin-mercado-libre', 'the-founder-constant', 'the-founders-advantage', 'investing-through-volatility')) {
	$a = [System.IO.File]::ReadAllText((Join-Path $src "$art.html"))
	$a = $a.Replace('"assets/', '"' + $T + '/assets/')
	$a = $a.Replace("'assets/", "'" + $T + '/assets/')
	$a = $a.Replace('index.html#contact', '/contact/')
	$a = $a.Replace('"contact.html"','"/contact/"')
	$a = $a.Replace('index.html', '/')
	$a = $a.Replace('"approach.html"','"/investment-philosophy-and-process/"')
	$a = $a.Replace('"team.html"','"/people/"')
	$a = $a.Replace('"insights.html"','"/insights/"')
	$a = $a.Replace('"invest.html"','"/invest-with-us/"')
	$a = $a.Replace('"fund.html"','"/ziller-global-fund/"')
	$a = $a.Replace('"disclaimer.html', '"/disclaimer/')
	$a = $a.Replace('<link rel="stylesheet" href="styles.css" />', '')
	$a = $a -replace '<body class="([^"]+)">', '<body <?php body_class(''$1''); ?>>'
	$a = $a.Replace('</head>', "<?php wp_head(); ?>`r`n</head>")
	$a = $a.Replace('</body>', "<?php wp_footer(); ?>`r`n</body>")
	$a = $a -replace '\s*<title>.*?</title>', ''
	$a = $a -replace '\s*<meta name="description"[^>]*>', ''
	# Byline follows the WordPress post author (Posts > Edit > Author), so it can be
	# changed in WP without a rebuild. The source .html carries a preview name only.
	$a = $a -replace '(<div class="essay-meta">\s*<span>)[^<]*(</span>)', '$1<?php echo esc_html( get_the_author() ); ?>$2'
	$a = $a -replace '(<span class="essay-author-name">)[^<]*(</span>)', '$1<?php echo esc_html( get_the_author() ); ?>$2'
	[System.IO.File]::WriteAllText((Join-Path $theme "page-$art.php"), $a, $utf8)
	# Same markup as a single-post template too (WP hierarchy: single-post-{slug}.php),
	# so it can be published as a normal Post: listed on /insights/ with its
	# featured image and category, while the page itself renders standalone.
	[System.IO.File]::WriteAllText((Join-Path $theme "single-post-$art.php"), $a, $utf8)
}

# ── Fund page -> page-ziller-global-fund.php (serves the existing "Fund Information" page; old slug /ziller-global-fund/). Live
#    figures render SERVER-SIDE into the design's own markup via the existing
#    plugins: getPrice() (entry/exit, DB), the unitprices CSV (current NAV +
#    history), PDF_Manager (MPI). iNAV stays client-side on the ice-api REST
#    route. ──────────────────────────────────────────────────────────────
$f = [System.IO.File]::ReadAllText((Join-Path $src "fund.html"))

# Latest monthly report -> live auto-detected URL (before the assets/ rewrite runs)
$reportHref = @'
href="<?php echo $ziller_report ? esc_url( $ziller_report ) : '#'; ?>"<?php if ( ! $ziller_report ) : ?> aria-disabled="true" onclick="return false;" style="opacity:.45;pointer-events:none;"<?php endif; ?>
'@
$f = $f.Replace('href="assets/docs/Ziller-Global-Fund-Active-ETF-May-2026-Report.pdf"', $reportHref.Trim())

# Fund-page video -> driven by the SAME Customizer field as the Quarterly Update page
# (Appearance > Customize > "Ziller - Quarterly Update"), so one paste updates both.
# Falls back to the current video ID if the field is left empty.
$f = $f.Replace('player.vimeo.com/video/1181798546?', 'player.vimeo.com/video/<?php echo esc_attr( ziller_vimeo_id( ''1181798546'' ) ); ?>?')

$f = $f.Replace('"assets/', '"' + $T + '/assets/')
$f = $f.Replace("'assets/", "'" + $T + '/assets/')
$f = $f.Replace('`assets/', '`' + $T + '/assets/')
$f = $f.Replace('https://www.zillerfm.com/wp-json/', '/wp-json/')   # iNAV REST -> same-origin
$f = $f.Replace('index.html#contact', '/contact/')
$f = $f.Replace('"contact.html"','"/contact/"')
$f = $f.Replace('index.html', '/')
$f = $f.Replace('"approach.html"','"/investment-philosophy-and-process/"')
$f = $f.Replace('"team.html"','"/people/"')
$f = $f.Replace('"insights.html"','"/insights/"')
$f = $f.Replace('"invest.html"','"/invest-with-us/"')
$f = $f.Replace('"fund.html"','"/ziller-global-fund/"')

$f = $f.Replace('"disclaimer.html', '"/disclaimer/')   # also catches disclaimer.html#zenith-rating
$f = $f.Replace('<link rel="stylesheet" href="styles.css" />', '')
$f = $f.Replace('<script src="prefetch.js" defer></script>', '')
$f = $f.Replace('<body class="page-fund">', "<body <?php body_class('page-fund'); ?>>")
$f = $f.Replace('</head>', "<?php wp_head(); ?>`r`n</head>")
$f = $f.Replace('</body>', "<?php wp_footer(); ?>`r`n</body>")
$f = $f -replace '\s*<title>.*?</title>', ''
$f = $f -replace '\s*<meta name="description"[^>]*>', ''

# Live-figure markup (single-quoted here-strings so PHP $vars/quotes stay literal).
# Every figure comes from the unitprices CSV, matching the plugin's ajax.php:
#   col 1 = entry/buy, col 2 = exit/sell, col 3 = date, col 4 = NAV.
$navVal = @'
<p class="fund-data-value" aria-live="polite"><?php echo ( $ziller_row && is_numeric( $ziller_row[4] ) ) ? '$' . number_format( (float) $ziller_row[4], 4 ) : 'Data feed required'; ?></p>
'@
$navAsof = @'
<p class="fund-muted-small"><?php echo $ziller_date ? 'As at ' . esc_html( $ziller_date ) : ''; ?></p>
'@
$entryVal = @'
<p class="fund-data-value" aria-live="polite"><?php echo ( $ziller_row && is_numeric( $ziller_row[1] ) ) ? '$' . number_format( (float) $ziller_row[1], 4 ) : 'Data feed required'; ?></p>
'@
$exitVal = @'
<p class="fund-data-value" aria-live="polite"><?php echo ( $ziller_row && is_numeric( $ziller_row[2] ) && (float) $ziller_row[2] > 0 ) ? '$' . number_format( (float) $ziller_row[2], 4 ) : '&mdash;'; ?></p>
'@
$upAsof = @'
<p class="fund-muted-small"><?php echo $ziller_date ? 'As at ' . esc_html( $ziller_date ) : ''; ?></p>
'@
$mpiLink = @'
<?php if ( $ziller_mpi && ! empty( $ziller_mpi['url'] ) ) : ?><a class="btn btn-outline" href="<?php echo esc_url( $ziller_mpi['url'] ); ?>" download target="_blank" rel="noopener noreferrer">Download PDF</a><?php else : ?><a class="btn btn-outline fund-disabled" href="#" aria-disabled="true" onclick="return false;">Download PDF</a><?php endif; ?>
'@
$mpiDate = @'
<p class="fund-muted-small"><?php echo ( $ziller_mpi && $ziller_mgr && ! empty( $ziller_mpi['date'] ) ) ? esc_html( $ziller_mgr->format_date( $ziller_mpi['date'] ) ) : 'Latest holdings disclosure (PDF).'; ?></p>
'@

$f = $f.Replace('<p class="fund-data-value fund-placeholder" id="nav-value" aria-live="polite">Data feed required</p>', $navVal.Trim())
$f = $f.Replace('<p class="fund-muted-small" id="nav-asof"></p>', $navAsof.Trim())
$f = $f.Replace('<p class="fund-data-value fund-placeholder" id="nav-entry" aria-live="polite">Data feed required</p>', $entryVal.Trim())
$f = $f.Replace('<p class="fund-muted-small" id="nav-entry-asof"></p>', $upAsof.Trim())
$f = $f.Replace('<p class="fund-data-value fund-placeholder" id="nav-exit" aria-live="polite">Data feed required</p>', $exitVal.Trim())
$f = $f.Replace('<p class="fund-muted-small" id="nav-exit-asof"></p>', $upAsof.Trim())
$f = $f.Replace('<a class="btn btn-outline fund-disabled" id="mpi-link" href="#" aria-disabled="true" onclick="return false;" target="_blank" rel="noopener noreferrer">Download PDF</a>', $mpiLink.Trim())
$f = $f.Replace('<p class="fund-muted-small" id="mpi-date">Latest disclosure loads automatically.</p>', $mpiDate.Trim())
# CSV download: self-contained data URI built from the CSV (immune to file-access rules)
$f = $f.Replace('/api/nav?format=csv&amp;code=A0ZFGF', '<?php echo $ziller_csv_uri; ?>')

# Replace the whole Cloudflare data-fetch IIFE (iNAV + dead /api/nav + /api/mpi
# blocks) with a clean iNAV-only version. Everything else is now server-rendered,
# so the page's only live fetch is the same-origin ice-api REST route.
$inavClean = @'
(function () {
      var valueEl = document.getElementById('inav-value');
      var asOfEl  = document.getElementById('inav-asof');
      if (!valueEl) return;

      // Live "As at" clock: ticks every second in Australia/Sydney time
      // (mirrors the old Unit Price plugin). Price refreshes every 60s below.
      function tick() {
        if (!asOfEl) return;
        var parts = {};
        new Intl.DateTimeFormat('en-AU', {
          timeZone: 'Australia/Sydney', hour12: true,
          year: 'numeric', month: '2-digit', day: '2-digit',
          hour: '2-digit', minute: '2-digit', second: '2-digit'
        }).formatToParts(new Date()).forEach(function (x) { parts[x.type] = x.value; });
        asOfEl.textContent = 'As at ' + parts.hour + ':' + parts.minute + ':' + parts.second +
          ' ' + String(parts.dayPeriod || '').toUpperCase() +
          ' ' + parts.day + '/' + parts.month + '/' + parts.year;
      }

      function refresh() {
        fetch('/wp-json/ice-api/v1/pricing?code=ZILR', { cache: 'no-store' })
          .then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); })
          .then(function (data) {
            if (!data || !data.content) return;
            var doc = new DOMParser().parseFromString(data.content, 'text/html');
            var p = doc.querySelector('.inav_price_container h3');
            var price = p ? p.textContent.trim() : '';
            if (!/\d/.test(price)) return;
            valueEl.textContent = price;
            valueEl.classList.remove('fund-placeholder');
          })
          .catch(function () {});
      }

      tick();    setInterval(tick, 1000);
      refresh(); setInterval(refresh, 60000);
    })();
'@
$f = [regex]::Replace($f, '(?s)\(function \(\) \{\s+var REFRESH_MS = 60000;.*?\r?\n    \}\)\(\);', { param($m) $inavClean.Trim() })

# Historical NAV rows from the plugin CSV (regex; scriptblock keeps replacement literal)
$histRepl = @'
<tbody>
<?php if ( ! empty( $ziller_rows ) ) : foreach ( array_slice( $ziller_rows, 0, 12 ) as $r ) : ?>
<tr><td><?php echo esc_html( $r[3] ); ?></td><td>$<?php echo esc_html( number_format( (float) $r[4], 4 ) ); ?></td></tr>
<?php endforeach; else : ?>
<tr><td colspan="2">Data feed required</td></tr>
<?php endif; ?>
</tbody>
'@
$f = [regex]::Replace($f, '(?s)<tbody id="hist-nav-body">.*?</tbody>', { param($m) $histRepl })

# Prelude: read the unitprices CSV once; derive current figures + history + a
# downloadable data URI from it (matches the plugin's ajax.php column layout).
$fundPrelude = @'
<?php
/* Ziller Fund page - live figures from the unitprices CSV (matches plugin ajax.php + [hist_apinav]). */
$ziller_mgr  = class_exists( 'PDF_Manager' ) ? new PDF_Manager() : null;      // MPI (PDF Downloader)
$ziller_mpi  = $ziller_mgr ? $ziller_mgr->get_latest_pdf() : null;
$ziller_rows = array();                                                       // unitprices CSV data rows
$ziller_csv  = WP_CONTENT_DIR . '/plugins/unitprices/A0ZFGF.csv';
if ( file_exists( $ziller_csv ) ) {
	$all = array_map( 'str_getcsv', file( $ziller_csv ) );
	if ( $all ) { array_shift( $all ); }
	foreach ( $all as $r ) {
		if ( is_array( $r ) && count( $r ) >= 5 && trim( (string) $r[3] ) !== '' ) {
			$ziller_rows[] = $r;
		}
	}
	usort( $ziller_rows, function ( $a, $b ) { return strtotime( $b[3] ) - strtotime( $a[3] ); } );
}
$ziller_row  = ! empty( $ziller_rows ) ? $ziller_rows[0] : null;              // newest row: [1]=entry, [2]=exit, [3]=date, [4]=NAV
$ziller_date = $ziller_row ? date( 'd M Y', strtotime( $ziller_row[3] ) ) : '';
$ziller_csv_data = "Date,NAV Price\r\n";
foreach ( $ziller_rows as $r ) { $ziller_csv_data .= $r[3] . ',' . $r[4] . "\r\n"; }
$ziller_csv_uri = 'data:text/csv;charset=utf-8,' . rawurlencode( $ziller_csv_data );
$ziller_report = get_transient( 'ziller_monthly_report' );                    // latest monthly report (MMYY_ZILR.pdf)
if ( false === $ziller_report ) {
	$ziller_report = '';
	$base = strtotime( date( 'Y-m-01' ) );
	for ( $i = 0; $i <= 3; $i++ ) {
		$url  = 'https://www.zillerfm.com/wp-content/uploads/' . date( 'my', strtotime( "-$i month", $base ) ) . '_ZILR.pdf';
		$head = wp_remote_head( $url, array( 'timeout' => 4, 'redirection' => 2 ) );
		if ( ! is_wp_error( $head ) && (int) wp_remote_retrieve_response_code( $head ) === 200 ) { $ziller_report = $url; break; }
	}
	set_transient( 'ziller_monthly_report', $ziller_report, $ziller_report ? 12 * HOUR_IN_SECONDS : HOUR_IN_SECONDS );
}
/* No bundled fallback PDF (keeps the theme upload small); the report button below disables itself when no live MMYY_ZILR.pdf is found. */
?>

'@
$f = $fundPrelude + $f

[System.IO.File]::WriteAllText((Join-Path $theme "page-ziller-global-fund.php"), $f, $utf8)

# Inline page script (footer year + mobile menu), reused by the sub-page loop and single.php.
$contactScript = @'
<script>
  (function () {
    var y = document.getElementById('year'); if (y) y.textContent = new Date().getFullYear();
    var t = document.querySelector('.menu-toggle');
    if (!t) return;
    t.addEventListener('click', function () {
      var open = t.getAttribute('aria-expanded') === 'true';
      t.setAttribute('aria-expanded', String(!open));
      document.body.classList.toggle('nav-open', !open);
    });
    document.querySelectorAll('.primary-nav a').forEach(function (a) {
      a.addEventListener('click', function () { document.body.classList.remove('nav-open'); t.setAttribute('aria-expanded', 'false'); });
    });
  })();
</script>
'@


# ── Insights -> page-insights.php: DYNAMIC listing that queries WP Posts and
#    renders them in the existing card design. Filter tabs come from the post
#    categories. All the page's own scripts (curtain, reveal, filter, photo
#    fade-in) are kept and work on the generated cards. ──
$i = [System.IO.File]::ReadAllText((Join-Path $src "insights.html"))
$i = $i.Replace('"assets/', '"' + $T + '/assets/')
$i = $i.Replace("'assets/", "'" + $T + '/assets/')
$i = $i.Replace('`assets/', '`' + $T + '/assets/')
$i = $i.Replace('index.html#contact', '/contact/')
$i = $i.Replace('"contact.html"','"/contact/"')
$i = $i.Replace('index.html', '/')
$i = $i.Replace('"approach.html"','"/investment-philosophy-and-process/"')
$i = $i.Replace('"team.html"','"/people/"')
$i = $i.Replace('"insights.html"','"/insights/"')
$i = $i.Replace('"invest.html"','"/invest-with-us/"')
$i = $i.Replace('"fund.html"','"/ziller-global-fund/"')

$i = $i.Replace('"disclaimer.html', '"/disclaimer/')   # also catches disclaimer.html#zenith-rating
$i = $i.Replace('<link rel="stylesheet" href="styles.css" />', '')
$i = $i.Replace('<script src="prefetch.js" defer></script>', '')
$i = $i.Replace('<body class="page-insights">', "<body <?php body_class('page-insights'); ?>>")
$i = $i.Replace('</head>', "<?php wp_head(); ?>`r`n</head>")
$i = $i.Replace('</body>', "<?php wp_footer(); ?>`r`n</body>")
$i = $i -replace '\s*<title>.*?</title>', ''
$i = $i -replace '\s*<meta name="description"[^>]*>', ''

$insTabs = @'
<nav class="ins-tabs" aria-label="Filter essays">
<?php
        $ins_umbrella    = get_term_by( 'name', 'Insights', 'category' );
        $ins_umbrella_id = $ins_umbrella ? (int) $ins_umbrella->term_id : 0;
        $ins_first       = true;
        foreach ( get_categories( array( 'hide_empty' => true, 'exclude' => $ins_umbrella_id ? array( $ins_umbrella_id ) : array() ) ) as $ins_term ) :
          // Tabs = the parent categories only: top-level (Articles) or direct children
          // of the Insights umbrella (Media, Videos & Webinars sit under it in WP).
          // Deeper sub-categories (Founder in Focus etc.) label cards, never tabs.
          if ( (int) $ins_term->parent !== 0 && (int) $ins_term->parent !== $ins_umbrella_id ) { continue; }
?>
          <button class="ins-filter<?php echo $ins_first ? ' is-active' : ''; ?>" data-filter="<?php echo esc_attr( $ins_term->slug ); ?>"><?php echo esc_html( $ins_term->name ); ?></button>
<?php $ins_first = false; endforeach; ?>
        </nav>
        <?php // "As featured in": shown only while the Media / Videos & Webinars tab is active (CSS :has on .ins-grid[data-filter]). ?>
        <div class="featured-in" aria-label="As featured in">
          <span class="featured-in-label">As featured in</span>
          <?php foreach ( array( 'afr', 'aus', 'lw', 'ms', 'fs' ) as $ins_fk ) { echo ziller_outlet_mark( $ins_fk ); } ?>
        </div>
'@
# The static page's own "As featured in" row (GitHub preview) goes too: $insTabs brings the PHP one.
$i = [regex]::Replace($i, '(?s)<nav class="ins-tabs" aria-label="Filter essays">.*?</nav>(\s*<!-- "As featured in".*?<div class="featured-in".*?</div>)?', { param($m) $insTabs.Trim() })

$insGrid = @'
<?php
        $ins_umbrella    = get_term_by( 'name', 'Insights', 'category' );
        $ins_umbrella_id = $ins_umbrella ? (int) $ins_umbrella->term_id : 0;
        $ins_args = array( 'post_type' => 'post', 'post_status' => 'publish', 'posts_per_page' => 30, 'ignore_sticky_posts' => true );
        if ( $ins_umbrella_id ) { $ins_args['cat'] = $ins_umbrella_id; }
        $ins_q = new WP_Query( $ins_args );
        if ( $ins_q->have_posts() ) : while ( $ins_q->have_posts() ) : $ins_q->the_post();
          // Kicker prefers the SUB-category (Founder in Focus / Thought Piece / ...);
          // the top-level category (Articles / Media / ...) drives the filter attr.
          $ins_sub = null; $ins_top = null;
          foreach ( get_the_category() as $ins_cc ) {
            if ( $ins_umbrella_id && (int) $ins_cc->term_id === $ins_umbrella_id ) { continue; }
            if ( $ins_cc->parent && (int) $ins_cc->parent !== $ins_umbrella_id ) { if ( ! $ins_sub ) { $ins_sub = $ins_cc; } }
            else { if ( ! $ins_top ) { $ins_top = $ins_cc; } }
          }
          // tagged only with a sub-category? climb to its top-level ancestor so filtering still works
          if ( ! $ins_top && $ins_sub ) {
            $ins_anc = get_ancestors( $ins_sub->term_id, 'category' );
            $ins_anc = array_values( array_diff( $ins_anc, array( $ins_umbrella_id ) ) );
            $ins_top = $ins_anc ? get_term( end( $ins_anc ), 'category' ) : $ins_sub;
          }
          $ins_cat = $ins_sub ? $ins_sub : $ins_top;   // label
          $ins_filt = $ins_top ? $ins_top : $ins_cat;  // filter slug
          $ins_img = get_the_post_thumbnail_url( get_the_ID(), 'large' );
          $ins_outlet = ( $ins_filt && in_array( $ins_filt->slug, array( 'media', 'videos-webinars' ), true ) ) ? ziller_post_outlet( get_the_ID() ) : '';
        ?>
          <?php $ins_d = ( $ins_q->current_post % 3 ) * 0.06; // stagger the scroll-reveal like the static page (0/.06s/.12s per row) ?>
          <article class="ins-card" data-category="<?php echo esc_attr( $ins_filt ? $ins_filt->slug : 'insight' ); ?>" data-reveal<?php if ( $ins_d > 0 ) : ?> style="--d:<?php echo esc_attr( $ins_d ); ?>s"<?php endif; ?>>
            <a class="ins-card-link" href="<?php the_permalink(); ?>">
              <div class="ins-card-media ins-card-media--photo"<?php if ( $ins_img ) echo " style=\"--ins-img:url('" . esc_url( $ins_img ) . "')\""; ?>>
                <span class="ins-card-kicker"><span class="ins-card-dot"></span><?php echo esc_html( $ins_cat ? $ins_cat->name : 'Insight' ); ?></span>
                <?php if ( $ins_outlet ) : ?><span class="ins-outlet-scrim" aria-hidden="true"></span><span class="ins-outlet"><?php echo ziller_outlet_mark( $ins_outlet ); ?></span><?php endif; ?>
                <div class="ins-card-cap">
                  <h3 class="ins-card-title"><?php the_title(); ?></h3>
                  <p class="ins-card-byline">by <?php the_author(); ?></p>
                </div>
              </div>
            </a>
          </article>
        <?php endwhile; wp_reset_postdata(); else : ?>
          <p style="grid-column:1/-1;color:var(--ink-mute);">No insights published yet.</p>
        <?php endif; ?>
'@
$i = [regex]::Replace($i, '(?s)<article class="ins-card".*</article>', { param($m) $insGrid.Trim() })

$insSub = 'href="/contact/"'
$i = $i.Replace('onsubmit="return false;"', '')
$i = [regex]::Replace($i, '(?s)<form class="ins-subscribe-form"[^>]*>.*?</form>', { param($m) '<a class="btn btn-primary" href="/contact/">Subscribe</a>' })

[System.IO.File]::WriteAllText((Join-Path $theme "page-insights.php"), $i, $utf8)

# ── single.php: essay/article template for WP Posts (matches the essay layout;
#    featured image = portrait, excerpt = epigraph, the_content = body). ──
$sShell = [System.IO.File]::ReadAllText((Join-Path $src "approach.html"))
$sHead  = $sShell.Substring(0, $sShell.IndexOf('<main'))
$sfs    = $sShell.IndexOf('<footer class="site-footer">')
$sfe    = $sShell.IndexOf('</footer>') + '</footer>'.Length
$sFoot  = $sShell.Substring($sfs, $sfe - $sfs)

$essayStyle = @'
<style>
  /* WP-authored blockquotes deliberately have NO rule here: they inherit the
     house quote treatment from styles.css (2px accent rule, sans, flush
     left, full measure), which matches .essay-inline-quote on the static
     pages. A former rule here made them centred serif pull-quotes at 32ch,
     which outranked the stylesheet on both specificity and load order. */
  /* Hide the Reading Time WP plugin's injected "Reading Time: N minutes" span
     (overrides its inline display:block); the essay header shows a computed
     "N min read" instead. */
  .essay-body .rt-reading-time, .essay-body .span-reading-time { display: none !important; }
</style>
'@

$essayMain = @'
<?php if ( have_posts() ) : while ( have_posts() ) : the_post();
/* Epigraph under the title: the manual excerpt when set; otherwise, for Founder
   in Focus posts, hoist the article's opening quote paragraph out of the body --
   matches the static essays, where the hero quote sits directly under the title. */
$ziller_body     = apply_filters( 'the_content', get_the_content() );
$ziller_epigraph = has_excerpt() ? get_the_excerpt() : '';
if ( '' === $ziller_epigraph && has_category( 'founder-in-focus' ) && preg_match_all( '/<(p|h[1-6])\b[^>]*>.*?<\/\1>/s', $ziller_body, $ziller_pp ) ) {
	foreach ( array_slice( $ziller_pp[0], 0, 6 ) as $ziller_p ) {
		$ziller_txt = trim( wp_strip_all_tags( $ziller_p ) );
		// skip empties and WPBakery shortcode wrappers ("[vc_row...]" paragraphs)
		if ( '' === $ziller_txt || '[' === substr( $ziller_txt, 0, 1 ) ) { continue; }
		if ( strlen( $ziller_txt ) < 600 && preg_match( '/^["\x{2018}\x{2019}\x{201C}\']/u', $ziller_txt ) ) {
			$ziller_epigraph = $ziller_txt;
			$ziller_pos = strpos( $ziller_body, $ziller_p );
			if ( false !== $ziller_pos ) { $ziller_body = substr_replace( $ziller_body, '', $ziller_pos, strlen( $ziller_p ) ); }
		}
		break; // the first real paragraph decides
	}
}
?>
  <main class="essay-page">
    <article class="essay">
      <nav class="essay-back-wrap">
        <div class="container essay-container">
          <a href="/insights/" class="essay-back">&larr; Insights</a>
        </div>
      </nav>
      <?php
      // Hero image only for Articles (the full essay treatment). Media and
      // Videos & Webinars go straight into the title + body — no portrait.
      if ( has_category( 'articles' ) ) :
        $ziller_hero = function_exists( 'get_field' ) ? get_field( 'hero_image' ) : 0;
        if ( $ziller_hero ) : ?>
      <figure class="essay-portrait"><?php echo wp_get_attachment_image( (int) $ziller_hero, 'full', false, array( 'alt' => esc_attr( get_the_title() ) ) ); ?></figure>
      <?php elseif ( has_post_thumbnail() ) : ?>
      <figure class="essay-portrait"><?php the_post_thumbnail( 'large' ); ?></figure>
      <?php endif; endif; ?>
      <header class="essay-header">
        <div class="container essay-container">
          <hr class="essay-rule" />
          <div class="essay-meta">
            <?php /* WRITER, not the category. The sub-category (Founder in Focus etc.) led this line until 2026-09-09; the writer's name replaced it. The category is still carried by the Insights listing cards, so nothing is lost, and the byline is what a reader wants at the top of an article. Guarded on a non-empty name so a post with no resolvable author drops the slot instead of printing an empty span and a dangling dot. This used to appear LATER in the line and only on 'articles'; it now leads on every post type, because it is occupying the slot the category held everywhere. The "Written by" block in .essay-foot still repeats it, deliberately. */ $eauthor = get_the_author(); if ( $eauthor ) : ?><span><?php echo esc_html( $eauthor ); ?></span><span class="essay-meta-dot">&middot;</span><?php endif; ?>
            <time datetime="<?php echo esc_attr( get_the_date( 'c' ) ); ?>"><?php echo esc_html( get_the_date( 'F Y' ) ); ?></time>
            <?php if ( ! has_category( 'videos-webinars' ) ) : // "N min read" is meaningless on video posts ?>
            <span class="essay-meta-dot">&middot;</span>
            <span><?php /* Strip only the [bracketed] shortcode tags and KEEP the text between them: strip_shortcodes() removes enclosing shortcodes WITH their inner content, and the old WPBakery posts keep the whole article inside [vc_column_text]...[/vc_column_text] -- it made every post "1 min read". */ echo (int) max( 1, round( str_word_count( wp_strip_all_tags( preg_replace( '/\[[^\]]*\]/', ' ', get_the_content() ) ) ) / 200 ) ); ?> min read</span>
            <?php endif; ?>
          </div>
          <h1 class="essay-title"><?php the_title(); ?></h1>
          <?php if ( $ziller_epigraph ) : ?>
          <blockquote class="essay-epigraph"><p><?php echo esc_html( $ziller_epigraph ); ?></p></blockquote>
          <?php endif; ?>
          <hr class="essay-rule" />
        </div>
      </header>
      <div class="essay-body">
        <div class="container essay-container">
          <?php echo $ziller_body; // the_content filters already applied above (epigraph hoisted out) ?>
          <?php if ( ! has_category( array( 'media', 'videos-webinars' ) ) ) : // writer's-views note is for our own articles, not media coverage or videos ?>
          <p class="essay-disclaimer">Please note that these are the views of the writer and not necessarily the views of Ziller. This article does not take into account your investment objectives, particular needs, or financial situation.</p>
          <?php endif; ?>
        </div>
      </div>
      <footer class="essay-foot">
        <div class="container essay-container">
          <div class="essay-author">
            <span class="essay-author-label">Written by</span>
            <span class="essay-author-name"><?php the_author(); ?></span>
          </div>
          <div class="essay-nav">
            <a href="/insights/" class="btn btn-outline">&larr; Back to Insights</a>
          </div>
        </div>
      </footer>
    </article>
  </main>
<?php endwhile; endif; ?>
'@

$s = $sHead + "`r`n" + $essayStyle + "`r`n" + $essayMain + "`r`n" + $sFoot + "`r`n" + $contactScript + "`r`n</body>`r`n</html>`r`n"
$s = $s.Replace('"assets/', '"' + $T + '/assets/')
$s = $s.Replace("'assets/", "'" + $T + '/assets/')
$s = $s.Replace('index.html#contact', '/contact/')
$s = $s.Replace('"contact.html"','"/contact/"')
$s = $s.Replace('index.html', '/')
$s = $s.Replace('"approach.html"','"/investment-philosophy-and-process/"')
$s = $s.Replace('"team.html"','"/people/"')
$s = $s.Replace('"insights.html"','"/insights/"')
$s = $s.Replace('"invest.html"','"/invest-with-us/"')
$s = $s.Replace('"fund.html"','"/ziller-global-fund/"')

$s = $s.Replace('"disclaimer.html', '"/disclaimer/')   # also catches disclaimer.html#zenith-rating
$s = $s.Replace(' aria-current="page"','')
$s = $s.Replace('<link rel="stylesheet" href="styles.css" />', '')
# Articles get the full essay treatment (page-essay: sticky hero portrait, content
# curtain w/ rounded edge + shadow -- all CSS gated on that class). Media and
# Videos & Webinars posts keep the flat layout.
$s = $s.Replace('<body class="page-approach">', "<body <?php body_class( has_category( 'articles' ) ? 'single-essay page-essay' : 'single-essay' ); ?>>")
$s = $s.Replace('</head>', "<?php wp_head(); ?>`r`n</head>")
$s = $s.Replace('</body>', "<?php wp_footer(); ?>`r`n</body>")
$s = $s -replace '\s*<title>.*?</title>', ''
$s = $s -replace '\s*<meta name="description"[^>]*>', ''
[System.IO.File]::WriteAllText((Join-Path $theme "single.php"), $s, $utf8)

# style.css (theme identity header - required by WP)
$styleHead = @'
/*
Theme Name: Ziller
Theme URI: https://www.zillerfm.com/
Author: Ziller Funds Management
Description: Bespoke front-end for Ziller Funds Management (Riccione / Formata typography, founder carousel, editorial layout). Replaces the Bridge theme. The design lives in styles.css, enqueued by functions.php.
Version: 0.1.0
Requires at least: 6.0
Requires PHP: 7.4
Text Domain: ziller
*/
'@
# Stamp a fresh, monotonically increasing version each build. functions.php passes
# this version to wp_enqueue_style/script as ?ver=..., so a stale styles.css or
# script.js can never be served from browser/plugin caches after a theme upload
# (with a fixed version, WP kept emitting the same URL and caches never refreshed).
$styleHead = $styleHead.Replace('Version: 0.1.0', 'Version: 0.1.' + (Get-Date -Format 'yyyyMMddHHmm'))
[System.IO.File]::WriteAllText((Join-Path $theme "style.css"), $styleHead, $utf8)

# ── functions.php ───────────────────────────────────────────────────────
$functions = @'
<?php
/**
 * Ziller theme — serves the bespoke static design as a WordPress theme.
 */

if ( ! function_exists( 'ziller_setup' ) ) {
	function ziller_setup() {
		add_theme_support( 'title-tag' );
		add_theme_support( 'post-thumbnails' );
		add_theme_support( 'html5', array( 'search-form', 'gallery', 'caption', 'style', 'script' ) );
		add_theme_support( 'automatic-feed-links' );
		register_nav_menus( array( 'primary' => 'Primary Menu' ) );
	}
	add_action( 'after_setup_theme', 'ziller_setup' );
}

function ziller_assets() {
	$uri = get_template_directory_uri();
	$ver = wp_get_theme()->get( 'Version' );

	// Bespoke stylesheet. Its url("assets/...") refs resolve relative to this
	// file, i.e. the theme directory, so no path rewriting is needed there.
	wp_enqueue_style( 'ziller-main', $uri . '/styles.css', array(), $ver );

	// script.js powers the HOME page only (carousel, counters, chart). Sub-pages
	// ship their own inline scripts, so it is kept off them. It reads
	// window.ZILLER_ASSETS to build image URLs from the theme directory.
	if ( is_front_page() ) {
		wp_enqueue_script( 'ziller-main', $uri . '/script.js', array(), $ver, true );
		wp_add_inline_script(
			'ziller-main',
			'window.ZILLER_ASSETS=' . wp_json_encode( trailingslashit( $uri ) ) . ';',
			'before'
		);
		wp_add_inline_script(
			'ziller-main',
			'window.ZILLER_SCENE_VIDEOS=' . wp_json_encode( (object) ziller_scene_video_map() ) . ';',
			'before'
		);
		// The 20-year founder-led performance chart. Shared with the Founder-led
		// Advantage page, which loads it from its own template instead (it is a
		// self-contained sub-page), so it is only enqueued here for the home page.
		wp_enqueue_script( 'ziller-founder-chart', $uri . '/founder-chart.js', array(), $ver, true );
	}
}
add_action( 'wp_enqueue_scripts', 'ziller_assets' );

// Founder-panel scene videos live in the MEDIA LIBRARY, not the theme zip (they
// would triple its size and break the upload limit). Upload the 24s loops via
// Media > Add New keeping their filenames (nvidia.mp4, tesla.mp4, ...). This maps
// each filename to its Media Library URL; attachment titles default to the
// filename, so matching is by title. Cached for an hour; any new media upload
// clears the cache, so a freshly uploaded or replaced clip shows immediately.
// Founder-led Advantage landing page: Joseph's explainer clip. Same approach as
// the scene videos — upload the file to Media > Add New named
// "founder-led-advantage.mp4" and it is picked up here. Returns '' when nothing
// is uploaded, in which case the page shows the portrait plate with no player.
function ziller_advantage_video_url() {
	$url = get_transient( 'ziller_advantage_video' );
	if ( is_string( $url ) ) { return $url; }
	$q = new WP_Query( array(
		'post_type'      => 'attachment',
		'post_status'    => 'inherit',
		'post_mime_type' => 'video/mp4',
		'posts_per_page' => 1,
		'title'          => 'founder-led-advantage',
		'orderby'        => 'date',
		'order'          => 'DESC',
		'fields'         => 'ids',
		'no_found_rows'  => true,
	) );
	$url = $q->posts ? (string) wp_get_attachment_url( $q->posts[0] ) : '';
	set_transient( 'ziller_advantage_video', $url, HOUR_IN_SECONDS );
	return $url;
}

function ziller_scene_video_map() {
	$map = get_transient( 'ziller_scene_videos' );
	if ( is_array( $map ) ) { return $map; }
	$files = array(
		'tesla.mp4', 'nvidia.mp4', 'palantir.mp4', 'coinbase.mp4', 'xpeng.mp4',
		'figma.mp4', 'rocketlab.mp4', 'axon.mp4', 'lumine.mp4', 'fortinet.mp4',
		'catl.mp4', 'mercadolibre.mp4', 'roblox.mp4', 'kaspi.mp4',
	);
	$map = array();
	foreach ( $files as $f ) {
		$q = new WP_Query( array(
			'post_type'      => 'attachment',
			'post_status'    => 'inherit',
			'post_mime_type' => 'video/mp4',
			'posts_per_page' => 1,
			'title'          => pathinfo( $f, PATHINFO_FILENAME ),
			'orderby'        => 'date',
			'order'          => 'DESC',
			'fields'         => 'ids',
			'no_found_rows'  => true,
		) );
		if ( $q->posts ) {
			$url = wp_get_attachment_url( $q->posts[0] );
			if ( $url ) { $map[ $f ] = $url; }
		}
	}
	set_transient( 'ziller_scene_videos', $map, HOUR_IN_SECONDS );
	return $map;
}
add_action( 'add_attachment', 'ziller_scene_video_flush' );
add_action( 'delete_attachment', 'ziller_scene_video_flush' );
function ziller_scene_video_flush() {
	delete_transient( 'ziller_scene_videos' );
	delete_transient( 'ziller_advantage_video' );
}

// Preserve the design's per-page body classes (CSS targets .page-home etc.).
function ziller_body_class( $classes ) {
	if ( is_front_page() ) {
		$classes[] = 'page-home';
	}
	return $classes;
}
add_filter( 'body_class', 'ziller_body_class' );

// Browser-tab / <title>: render as "Page | Ziller FM" (pipe separator) and give the
// two lower-cased Pages nicer labels. Uses WordPress core's title-tag hooks. NOTE:
// if an SEO plugin (Rank Math / Yoast) is active and takes over the document title,
// set the separator + page titles in that plugin's "Titles & Meta" settings instead.
add_filter( 'document_title_separator', 'ziller_title_separator' );
function ziller_title_separator( $sep ) {
	return '|';
}

add_filter( 'document_title_parts', 'ziller_title_parts' );
function ziller_title_parts( $parts ) {
	if ( is_page() ) {
		$nice = array(
			'funds'  => 'Fund',
			'invest' => 'Invest',
		);
		$slug = get_post_field( 'post_name', get_queried_object_id() );
		if ( isset( $nice[ $slug ] ) ) {
			$parts['title'] = $nice[ $slug ];
		}
	}
	return $parts;
}

// Home-page performance figures -- editable at Appearance > Customize > "Ziller -
// Home Figures", so month-end updates need no theme rebuild/re-upload. front-page.php
// reads these via get_theme_mod() with the current values as defaults.
add_action( 'customize_register', 'ziller_customize_figures' );
function ziller_customize_figures( $wp_customize ) {
	$wp_customize->add_section( 'ziller_figures', array(
		'title'       => 'Ziller - Home Figures',
		'priority'    => 30,
		'description' => 'Performance figures on the home page. Enter the number only, no % sign (e.g. 19.7).',
	) );
	$ziller_fig = array(
		'ziller_return_pa'      => array( 'Net return p.a. since inception (%)', '19.7' ),
		'ziller_outperformance' => array( 'Outperformance since inception (%)', '21.7' ),
		'ziller_return_incep'   => array( 'Total return since inception (%)', '105.2' ),
	);
	foreach ( $ziller_fig as $id => $f ) {
		$wp_customize->add_setting( $id, array(
			'default'           => $f[1],
			'sanitize_callback' => 'ziller_sanitize_figure',
			'transport'         => 'refresh',
		) );
		$wp_customize->add_control( $id, array(
			'label'   => $f[0],
			'section' => 'ziller_figures',
			'type'    => 'text',
		) );
	}

	// Quarterly Performance Update video (page-quarterly-performance-update.php).
	// Paste a Vimeo ID or URL each quarter -- no rebuild needed.
	$wp_customize->add_section( 'ziller_quarterly', array(
		'title'       => 'Ziller - Quarterly Update',
		'priority'    => 31,
		'description' => 'Vimeo video ID or URL for the Quarterly Performance Update page. Update it each quarter.',
	) );
	$wp_customize->add_setting( 'ziller_quarterly_vimeo', array(
		'default'           => '',
		'sanitize_callback' => 'sanitize_text_field',
		'transport'         => 'refresh',
	) );
	$wp_customize->add_control( 'ziller_quarterly_vimeo', array(
		'label'   => 'Vimeo ID or URL',
		'section' => 'ziller_quarterly',
		'type'    => 'text',
	) );
}

// Keep a figure numeric: strip any %/comma/space, then require optional minus, digits,
// optional one decimal group; revert to the field default if invalid so the home page
// never shows a blank.
function ziller_sanitize_figure( $value, $setting ) {
	$value = str_replace( array( '%', ',', ' ' ), '', trim( (string) $value ) );
	return preg_match( '/^-?\d+(\.\d+)?$/', $value ) ? $value : $setting->default;
}

// ── Insights: outlet masthead on Media / Videos & Webinars cards ─────────────
// No admin field: the outlet is worked out from the post itself. An explicit title
// keyword wins (e.g. "Buy Hold Sell" = Livewire); otherwise the publication whose
// domain is linked most often in the post body (every media post links its source).
// Logos live in the theme at assets/outlets/. To add an outlet: one row in each map.
function ziller_post_outlet( $post_id ) {
	$title = get_the_title( $post_id );
	foreach ( array(
		'Buy Hold Sell'      => 'lw',
		'Livewire'           => 'lw',
		'Morningstar'        => 'ms',
		'Financial Standard' => 'fs',
		'Financial Newswire' => 'fnw',
	) as $kw => $key ) {
		if ( stripos( $title, $kw ) !== false ) { return $key; }
	}
	$body = (string) get_post_field( 'post_content', $post_id );
	$best = ''; $hits = 0;
	foreach ( array(
		'afr'  => 'afr\.com',
		'aus'  => 'theaustralian\.com\.au',
		'lw'   => 'livewiremarkets\.com',
		'ms'   => 'morningstar\.com',
		'fs'   => 'financialstandard\.com\.au',
		'fnw'  => 'financialnewswire\.com\.au',
	) as $key => $re ) {
		$n = preg_match_all( '~' . $re . '~i', $body );
		if ( $n > $hits ) { $hits = $n; $best = $key; }
	}
	return $best;
}

// The mark itself: an image where we hold official artwork, else a text wordmark.
function ziller_outlet_mark( $key ) {
	$img = array(
		'afr' => array( 'afr.svg', 'Australian Financial Review', 15 ),
		'lw'  => array( 'livewire.png', 'Livewire', 17 ),
		'ms'  => array( 'morningstar.svg', 'Morningstar', 15 ),
		'fs'  => array( 'financial-standard.png', 'Financial Standard', 22 ),
		'fnw' => array( 'financial-newswire.png', 'Financial Newswire', 24 ),
	);
	if ( isset( $img[ $key ] ) ) {
		return '<img class="outlet-logo" src="' . esc_url( get_template_directory_uri() . '/assets/outlets/' . $img[ $key ][0] ) . '" alt="' . esc_attr( $img[ $key ][1] ) . '" style="--h:' . (int) $img[ $key ][2] . 'px" loading="lazy" decoding="async">';
	}
	if ( 'aus' === $key ) { return '<span class="outlet-wordmark outlet-wordmark--aus">The Australian</span>'; }
	return '';
}

// Quarterly video ID from the Customizer field (accepts a bare ID or any Vimeo URL);
// returns $default when unset. Shared by the Fund page and the Quarterly Update page.
function ziller_vimeo_id( $default = '' ) {
	$v = trim( (string) get_theme_mod( 'ziller_quarterly_vimeo', '' ) );
	return ( $v !== '' && preg_match( '/(\d{6,})/', $v, $m ) ) ? $m[1] : $default;
}

// Optional per-article "Hero image" (ACF Pro). Lets the article hero differ from
// the listing-card thumbnail (the featured image); falls back to the featured
// image when unset. No-op if ACF is not active.
add_action( 'acf/init', 'ziller_acf_fields' );
function ziller_acf_fields() {
	if ( ! function_exists( 'acf_add_local_field_group' ) ) { return; }
	acf_add_local_field_group( array(
		'key'      => 'group_ziller_article',
		'title'    => 'Article Media',
		'fields'   => array(
			array(
				'key'           => 'field_ziller_hero',
				'label'         => 'Hero image',
				'name'          => 'hero_image',
				'type'          => 'image',
				'return_format' => 'id',
				'preview_size'  => 'medium',
				'instructions'  => 'Optional. Shown large at the top of the article. If empty, the featured image is used. (The Insights listing card always uses the featured image.)',
			),
		),
		'location' => array(
			array(
				array( 'param' => 'post_type', 'operator' => '==', 'value' => 'post' ),
			),
		),
	) );
}
'@
[System.IO.File]::WriteAllText((Join-Path $theme "functions.php"), $functions, $utf8)

# ── index.php (required fallback template) ──────────────────────────────
$index = @'
<?php get_header(); ?>
<main id="top">
	<section class="container" style="padding:140px 0 100px;">
		<?php if ( have_posts() ) : while ( have_posts() ) : the_post(); ?>
			<article>
				<h1 class="section-title"><?php the_title(); ?></h1>
				<div><?php the_content(); ?></div>
			</article>
		<?php endwhile; endif; ?>
	</section>
</main>
<?php get_footer(); ?>
'@
[System.IO.File]::WriteAllText((Join-Path $theme "index.php"), $index, $utf8)

# ── script.js (prepend asset-base shim + point relative paths at theme) ──
$js = [System.IO.File]::ReadAllText((Join-Path $src "script.js"))
$js = $js.Replace('`assets/', '`${A}assets/')
$js = "var A=(typeof window!=='undefined'&&window.ZILLER_ASSETS)?window.ZILLER_ASSETS:'';`r`n" + $js
[System.IO.File]::WriteAllText((Join-Path $theme "script.js"), $js, $utf8)

# ── styles.css (verbatim) + assets the home page needs ──────────────────
Copy-Item (Join-Path $src "styles.css") (Join-Path $theme "styles.css")
# Shared 20-year performance chart: enqueued for the home page in functions.php,
# and loaded directly by the Founder-led Advantage template. No asset paths inside,
# so it ships verbatim (unlike script.js, which gets the asset-base shim below).
Copy-Item (Join-Path $src "founder-chart.js") (Join-Path $theme "founder-chart.js")
# Bundle the assets folder, minus the essay hero images: with Insights now driven
# by WP Posts, those images live in the media library, so dropping them keeps the
# theme zip small and the upload reliable.
Copy-Item (Join-Path $src "assets") (Join-Path $theme "assets") -Recurse
$essayImgDir = Join-Path $theme "assets\essays"
if (Test-Path $essayImgDir) { Remove-Item $essayImgDir -Recurse -Force }
# Standalone-article heroes stay in the theme: those pages are templates, not
# Media Library posts, so their images must ship with the theme.
foreach ($h in @('jensen-huang-hero.png', 'anthropic-hero.png')) {
	New-Item -ItemType Directory -Force $essayImgDir | Out-Null
	Copy-Item (Join-Path $src "assets\essays\$h") (Join-Path $essayImgDir $h)
}
# Drop the founder-panel scene VIDEOS (~45 MB): they are served from the Media
# Library (see ziller_scene_video_map in functions.php), not the theme. The scene
# STILLS stay — they are the video posters and the fallback for missing clips.
Get-ChildItem (Join-Path $theme "assets\scenes") -Filter *.mp4 | Remove-Item -Force
# Drop the full-res elon.png master (~1.7 MB): the Tesla card ships the optimised
# elon.webp derived from it; the master lives in the source tree only.
$elonMaster = Join-Path $theme "assets\founders\elon.png"
if (Test-Path $elonMaster) { Remove-Item $elonMaster -Force }
# Drop the ~3.9 MB bundled monthly-report PDF: the fund page auto-detects the LIVE
# MMYY_ZILR.pdf, so this copy is only a fallback and it bloats the upload past the
# server's size limit -> WordPress then reports the bogus "missing style.css" on the
# truncated upload. The report button disables itself if no live report is found.
$reportPdf = Join-Path $theme "assets\docs\Ziller-Global-Fund-Active-ETF-May-2026-Report.pdf"
if (Test-Path $reportPdf) { Remove-Item $reportPdf -Force }

# ── Zip it — entries MUST use forward slashes. Compress-Archive on PS 5.1
#    writes backslashes (ziller\style.css), which Linux/WordPress unzip can't
#    read -> bogus "missing style.css". Build the archive by hand instead. ──
if (Test-Path $zip) { Remove-Item $zip -Force }
Add-Type -AssemblyName System.IO.Compression | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
$base = (Split-Path $theme -Parent).TrimEnd('\') + '\'
$fs = [System.IO.File]::Open($zip, [System.IO.FileMode]::Create)
$arch = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
# Write explicit DIRECTORY entries before their files. A bare .NET ZipArchive writes
# only file entries (no folder entries); some WordPress unpackers then can't resolve
# the theme folder and reject the upload with the bogus "missing style.css". This makes
# the archive look like a normal zip tool's output (ziller/, ziller/assets/, ...).
$dirsSeen = @{}
foreach ($f in Get-ChildItem $theme -Recurse -File) {
	$rel = $f.FullName.Substring($base.Length).Replace('\','/')
	$segs = $rel.Split('/')
	$acc = ''
	for ($k = 0; $k -lt $segs.Length - 1; $k++) {
		$acc += $segs[$k] + '/'
		if (-not $dirsSeen.ContainsKey($acc)) {
			$dirsSeen[$acc] = $true
			$arch.CreateEntry($acc) | Out-Null      # directory entry (name ends in '/')
		}
	}
	$entry = $arch.CreateEntry($rel, [System.IO.Compression.CompressionLevel]::Optimal)
	$in = [System.IO.File]::ReadAllBytes($f.FullName)
	$out = $entry.Open()
	$out.Write($in, 0, $in.Length)
	$out.Dispose()
}
$arch.Dispose()
$fs.Dispose()

# --- Verify the zip (catches the WordPress "missing style.css" class of bugs) --
Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
$errs = @()
$expect = @('style.css','functions.php','header.php','footer.php','front-page.php','index.php','single.php',
            'page-investment-philosophy-and-process.php','page-people.php','page-invest-with-us.php',
            'page-ziller-global-fund.php','page-contact.php','page-insights.php',
            'page-disclaimer.php','page-subscribe.php','page-quarterly-performance-update.php',
            'page-jensen-huang-returns-to-nvidia.php','single-post-jensen-huang-returns-to-nvidia.php')
$z = [System.IO.Compression.ZipFile]::OpenRead($zip)
try {
  $names = @($z.Entries | ForEach-Object { $_.FullName })
  foreach ($e in $expect) { if ($names -notcontains "ziller/$e") { $errs += "missing template: $e" } }
  if (@($names | Where-Object { $_ -like '*\*' }).Count -gt 0) { $errs += 'backslash paths present (WordPress will reject the zip)' }
  $se = $z.Entries | Where-Object { $_.FullName -eq 'ziller/style.css' } | Select-Object -First 1
  if ($se) {
    $rdr = New-Object System.IO.StreamReader($se.Open())
    $hasHeader = $rdr.ReadToEnd().Contains('Theme Name:')
    $rdr.Close()
    if (-not $hasHeader) { $errs += 'style.css has no "Theme Name:" header' }
  }
  $phpCount = @($names | Where-Object { $_ -like 'ziller/*.php' }).Count
} finally { $z.Dispose() }

if ($errs.Count -gt 0) {
  Write-Host ""
  Write-Host "BUILD FAILED verification - do NOT upload:"
  $errs | ForEach-Object { Write-Host ("  - {0}" -f $_) }
  exit 1
}

# Pin the freshly built zip so OneDrive keeps it fully on this device (never a cloud
# placeholder). It is fully local right now; this stops OneDrive dehydrating it later.
# Run via cmd so attrib's output can't trip PowerShell's native-stderr handling.
& cmd /c "attrib -U +P ""$zip"" >nul 2>&1"

# Also drop a copy in Downloads (plain local disk, outside OneDrive -- no sync driver,
# no reparse point). If a Desktop upload ever hits the bogus "missing style.css" again
# (stale/partial bytes streamed mid-OneDrive-resync), upload this copy instead.
$deployDir = Join-Path $env:USERPROFILE 'Downloads'
if (-not (Test-Path $deployDir)) { $deployDir = $env:LOCALAPPDATA }
$deployZip = Join-Path $deployDir 'ziller-theme.zip'
Copy-Item $zip $deployZip -Force

Write-Host ""
Write-Host ("BUILD OK  ->  {0}" -f $zip)
Write-Host ("  size:      {0:N2} MB" -f ((Get-Item $zip).Length / 1MB))
Write-Host ("  templates: {0} .php files, style.css header present, forward-slash paths verified" -f $phpCount)
Write-Host ""
Write-Host "Upload: WP admin > Appearance > Themes > Add New Theme > Upload Theme > Replace current with uploaded."
Write-Host ("A plain local copy is also in {0} - if the Desktop upload ever hits the bogus" -f $deployZip)
Write-Host '"missing style.css" again (OneDrive mid-sync), upload the Downloads copy instead.'
