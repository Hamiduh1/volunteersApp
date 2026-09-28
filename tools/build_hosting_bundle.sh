#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PUBLIC_DIR="$ROOT_DIR/public"
SOURCE_DIR="$ROOT_DIR/docs/web"
TMP_DIR="$(mktemp -d)"

SITE_BASE="https://softsolutionstech.com"
MARKETING_BASE="https://www.softsolutionstech.com"
SUPPORT_EMAIL="support@softsolutionstech.com"
CURL_BIN="/usr/bin/curl"

cleanup() {
  rm -rf "$TMP_DIR"
}

trap cleanup EXIT

require_tool() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required tool: $1" >&2
    exit 1
  fi
}

download_url() {
  local url="$1"
  local target="$2"

  mkdir -p "$(dirname "$target")"
  if ! "$CURL_BIN" -fsSL "$url" -o "$target"; then
    rm -f "$target"
    printf "Failed to download page: %s\n" "$url" >&2
    return 1
  fi
}

download_relative_path() {
  local relative_path="$1"
  local target="$PUBLIC_DIR/$relative_path"

  if [ -f "$target" ]; then
    return 0
  fi

  mkdir -p "$(dirname "$target")"
  if ! "$CURL_BIN" -fsSL "$SITE_BASE/$relative_path" -o "$target"; then
    if ! "$CURL_BIN" -fsSL "$MARKETING_BASE/$relative_path" -o "$target"; then
      case "$relative_path" in
        assets/vendor/bootstrap-icons/fonts/bootstrap-icons.woff2)
          "$CURL_BIN" -fsSL "https://cdn.jsdelivr.net/npm/bootstrap-icons@1.11.3/font/fonts/bootstrap-icons.woff2" -o "$target" || true
          ;;
        assets/vendor/bootstrap-icons/fonts/bootstrap-icons.woff)
          "$CURL_BIN" -fsSL "https://cdn.jsdelivr.net/npm/bootstrap-icons@1.11.3/font/fonts/bootstrap-icons.woff" -o "$target" || true
          ;;
      esac

      if [ ! -f "$target" ]; then
        rm -f "$target"
        printf "Warning: skipped missing asset %s\n" "$relative_path" >&2
      fi
    fi
  fi
}

normalize_downloaded_html() {
  find "$PUBLIC_DIR" -name "*.html" -print0 | while IFS= read -r -d '' html_file; do
    perl -0pi -e 's{/cdn-cgi/l/email-protection[^"'"'"'"'"'"'> ]*}{mailto:support\@softsolutionstech.com}g' "$html_file"
    perl -0pi -e 's{\[email&#160;protected\]}{support\@softsolutionstech.com}g' "$html_file"
    perl -0pi -e 's/\sclass="__cf_email__"//g' "$html_file"
    perl -0pi -e 's/\sdata-cfemail="[^"]*"//g' "$html_file"
    perl -0pi -e 's{<script data-cfasync="false" src="/cdn-cgi/scripts/5c5dd728/cloudflare-static/email-decode.min.js"></script>}{}g' "$html_file"
    perl -0pi -e 's{href="privacy-policy\.html"}{href="/privacy/"}g' "$html_file"
    perl -0pi -e 's{mailto:support\.com}{mailto:support\@softsolutionstech.com}g' "$html_file"
    perl -0pi -e 's{>support\.com<}{>support\@softsolutionstech.com<}g' "$html_file"
  done
}

rebrand_wallet_experience() {
  find "$PUBLIC_DIR" -name "*.html" -print0 | while IFS= read -r -d '' html_file; do
    perl -0pi -e '
      s{/treo-wallet-imt\.html}{/wallet/}g;
      s{/treo-wallet-imt/}{/wallet/}g;
      s{/softsolutionstech-wallet\.html}{/wallet/}g;
      s{/softsolutionstech-wallet/}{/wallet/}g;
      s{Treo Wallet IMT}{SoftSolutionsTech Wallet}g;
      s{Explore Treo Wallet}{Explore SoftSolutionsTech Wallet}g;
      s{Treo Wallet}{SoftSolutionsTech Wallet}g;
    ' "$html_file"
  done

  if [ -f "$PUBLIC_DIR/sitemap.xml" ]; then
    perl -0pi -e '
      s{https://(?:www\.)?softsolutionstech\.com/treo-wallet-imt\.html}{https://softsolutionstech.com/wallet/}g;
      s{https://(?:www\.)?softsolutionstech\.com/softsolutionstech-wallet(?:\.html)?/?}{https://softsolutionstech.com/wallet/}g;
      s{https://(?:www\.)?softsolutionstech\.com/wallet\.html}{https://softsolutionstech.com/wallet/}g;
      s{https://softsolutionstech\.com/wallet//+}{https://softsolutionstech.com/wallet/}g;
    ' "$PUBLIC_DIR/sitemap.xml"
  fi

  if [ -f "$PUBLIC_DIR/assets/css/main.css" ]; then
    perl -0pi -e 's{# Treo Wallet IMT page}{# SoftSolutionsTech Wallet IMT page}g' "$PUBLIC_DIR/assets/css/main.css"
  fi
}

rewrite_footer_links() {
  find "$PUBLIC_DIR" -name "*.html" -print0 | while IFS= read -r -d '' html_file; do
    perl -0pi -e '
      s{<div class="col-lg-2 col-md-3 footer-links">\n        <h4>Company</h4>\n        <ul>\n.*?        </ul>\n      </div>}{<div class="col-lg-2 col-md-3 footer-links">\n        <h4>Company</h4>\n        <ul>\n          <li><a href="/#hero">Home</a></li>\n          <li><a href="/#about">About Us</a></li>\n          <li><a href="/#services">Services</a></li>\n          <li><a href="/careers.html">Careers</a></li>\n          <li><a href="/volunteersapp/">VolunteersApp</a></li>\n          <li><a href="/privacy/">Privacy Policy</a></li>\n          <li><a href="/terms/">Terms</a></li>\n          <li><a href="/aml-cft-guide/">AML/CFT</a></li>\n          <li><a href="/how-to-use/">How To Use</a></li>\n          <li><a href="/contact/">Contact</a></li>\n        </ul>\n      </div>}s;
    ' "$html_file"
  done
}

modernize_marketing_navigation() {
  find "$PUBLIC_DIR" -maxdepth 1 -name "*.html" ! -name "wallet.html" -print0 | while IFS= read -r -d '' html_file; do
    perl -0pi -e '
      s{<nav id="navmenu" class="navmenu">\s*<ul>.*?</ul>\s*</nav>}{<nav id="navmenu" class="navmenu">\n        <ul>\n          <li><a href="/#hero">Home</a></li>\n          <li><a href="/#about">About</a></li>\n          <li><a href="/wallet/">IMT</a></li>\n          <li><a href="/#services">Services</a></li>\n          <li><a href="/blog.html">Resources</a></li>\n          <li><a href="/careers.html">Careers</a></li>\n          <li><a href="/volunteersapp/">VolunteersApp</a></li>\n        </ul>\n      </nav>}s;
      s{New Release:\s*<a href="[^"]*" class="top-ribbon-link">VolunteersApp</a>}{New Release: <a href="/volunteersapp/" class="top-ribbon-link">VolunteersApp</a>}g;
      s{href="#about"([^>]*)>See VolunteersApp</a>}{href="/volunteersapp/"$1>See VolunteersApp</a>}g;
      s{href="/#about"([^>]*)>See VolunteersApp</a>}{href="/volunteersapp/"$1>See VolunteersApp</a>}g;
      s{class="btn-getstarted" href="index\.html#contact"}{class="btn-getstarted" href="/contact/"}g;
      s{class="btn-getstarted" href="/#contact"}{class="btn-getstarted" href="/contact/"}g;
      s{href="index\.html#contact">Support</a>}{href="/contact/">Support</a>}g;
      s{href="/#contact">Support</a>}{href="/contact/">Support</a>}g;
      s{href="index\.html#contact">Contact Us</a>}{href="/contact/">Contact Us</a>}g;
      s{href="/#contact">Contact Us</a>}{href="/contact/">Contact Us</a>}g;
    ' "$html_file"
  done
}

highlight_volunteersapp_homepage() {
  local index_file="$PUBLIC_DIR/index.html"
  [ -f "$index_file" ] || return 0

  perl -0pi -e '
    s{</section> <!-- Hero Section -->\n\n    <!-- About Section -->}{</section> <!-- Hero Section -->\n\n    <!-- VolunteersApp Spotlight Section -->\n    <section id="volunteersapp-spotlight" class="services section light-background">\n      <div class="container section-title" data-aos="fade-up">\n        <h2>VolunteersApp Access</h2>\n        <p>Use the VolunteersApp hub for organizer and employer portals, wallet access, compliance pages, and direct support links.</p>\n        <div class="d-flex flex-wrap justify-content-center gap-2 mt-3">\n          <a href="/volunteersapp/" class="btn btn-primary">Open VolunteersApp Hub</a>\n          <a href="/wallet/" class="btn btn-outline-primary">Open Wallet</a>\n        </div>\n      </div>\n\n      <div class="container" data-aos="fade-up" data-aos-delay="100">\n        <div class="row g-4">\n          <div class="col-lg-6" data-aos="fade-up" data-aos-delay="100">\n            <div class="service-card d-flex">\n              <div class="icon flex-shrink-0">\n                <i class="bi bi-grid-1x2"></i>\n              </div>\n              <div>\n                <h3>VolunteersApp Hub</h3>\n                <p>Start from one page for app access, help, compliance links, and live support routes.</p>\n                <a href="/volunteersapp/" class="read-more">Open Hub <i class="bi bi-arrow-right"></i></a>\n              </div>\n            </div>\n          </div>\n\n          <div class="col-lg-6" data-aos="fade-up" data-aos-delay="200">\n            <div class="service-card d-flex">\n              <div class="icon flex-shrink-0">\n                <i class="bi bi-calendar-event"></i>\n              </div>\n              <div>\n                <h3>Organizer Portal</h3>\n                <p>Create events, manage hosted listings, and review event applicants from a laptop.</p>\n                <a href="/organizer/" class="read-more">Open Organizer Portal <i class="bi bi-arrow-right"></i></a>\n              </div>\n            </div>\n          </div>\n\n          <div class="col-lg-6" data-aos="fade-up" data-aos-delay="300">\n            <div class="service-card d-flex">\n              <div class="icon flex-shrink-0">\n                <i class="bi bi-briefcase"></i>\n              </div>\n              <div>\n                <h3>Employer Portal</h3>\n                <p>Post opportunities, manage listings, and review volunteer applicants without wallet access.</p>\n                <a href="/employer/" class="read-more">Open Employer Portal <i class="bi bi-arrow-right"></i></a>\n              </div>\n            </div>\n          </div>\n\n          <div class="col-lg-6" data-aos="fade-up" data-aos-delay="400">\n            <div class="service-card d-flex">\n              <div class="icon flex-shrink-0">\n                <i class="bi bi-phone"></i>\n              </div>\n              <div>\n                <h3>SoftSolutionsTech Wallet</h3>\n                <p>See the international money transfer page, payout guidance, and direct transfer contact path.</p>\n                <a href="/wallet/" class="read-more">Open Wallet Page <i class="bi bi-arrow-right"></i></a>\n              </div>\n            </div>\n          </div>\n        </div>\n      </div>\n    </section><!-- /VolunteersApp Spotlight Section -->\n\n    <!-- About Section -->}s;
  ' "$index_file"
}

normalize_marketing_internal_routes() {
  find "$PUBLIC_DIR" -maxdepth 1 -name "*.html" -print0 | while IFS= read -r -d '' html_file; do
    perl -0pi -e '
      s{(href|src)=(["'"'"'])(?!https?:|mailto:|tel:|data:|javascript:|/|#)(assets/[^"'"'"']+)\2}{$1=$2/$3$2}g;
      s{href=(["'"'"'])(?!https?:|mailto:|tel:|data:|javascript:|/|#)([^"'"'"']+\.html(?:#[^"'"'"']*)?)\1}{href=$1/$2$1}g;
      s{href=(["'"'"'])/index\.html(#(?:hero|about|services|contact|faq))\1}{href=$1/$2$1}g;
    ' "$html_file"
  done
}

normalize_main_js_nav_routes() {
  local js_file="$PUBLIC_DIR/assets/js/main.js"
  [ -f "$js_file" ] || return 0

  perl -0pi -e "
    s{home: 'index\\.html#hero'}{home: '/#hero'}g;
    s{about: 'index\\.html#about'}{about: '/#about'}g;
    s{imt: 'treo-wallet-imt\\.html'}{imt: '/wallet/'}g;
    s{imt: '/treo-wallet-imt\\.html'}{imt: '/wallet/'}g;
    s{imt: '/softsolutionstech-wallet/'}{imt: '/wallet/'}g;
    s{services: 'index\\.html#services'}{services: '/#services'}g;
    s{resources: 'blog\\.html'}{resources: '/blog.html'}g;
    s{careers: 'careers\\.html'}{careers: '/careers.html'}g;
    s{contact: 'index\\.html#contact'}{contact: '/contact/'}g;
  " "$js_file"
}

create_clean_url_aliases() {
  local pages=(
    blog
    careers
    wallet
    software
    it
    cybersecurity
    ai
    case-studies
    whitepapers
    events
    client-portal
    partnerships
  )

  local page
  for page in "${pages[@]}"; do
    local source_file="$PUBLIC_DIR/$page.html"
    local alias_dir="$PUBLIC_DIR/$page"
    [ -f "$source_file" ] || continue
    mkdir -p "$alias_dir"
    cp "$source_file" "$alias_dir/index.html"
  done
}

customize_imt_page() {
  local imt_file="$PUBLIC_DIR/wallet.html"
  local imt_source="$SOURCE_DIR/softsolutionstech-wallet.html"
  [ -f "$imt_source" ] || return 0

  rm -f "$PUBLIC_DIR/treo-wallet-imt.html"
  rm -rf "$PUBLIC_DIR/treo-wallet-imt"
  rm -f "$PUBLIC_DIR/softsolutionstech-wallet.html"
  rm -rf "$PUBLIC_DIR/softsolutionstech-wallet"
  cp "$imt_source" "$imt_file"
}

collect_html_asset_paths() {
  local output_file="$1"

  : > "$output_file"
  find "$PUBLIC_DIR" -name "*.html" -print0 | while IFS= read -r -d '' html_file; do
    perl -nE '
      while (/(?:href|src)=["'"'"'"'"'"']([^"'"'"'"'"'"']+)["'"'"'"'"'"']/g) {
        say $1;
      }
    ' "$html_file" >> "$output_file"
  done
}

filter_relative_paths() {
  local input_file="$1"
  local output_file="$2"

  perl -ne '
    chomp;
    s/\r//g;
    s/#.*$//;
    s/\?.*$//;
    s{^\./}{};
    s{^/}{};
    next if $_ eq q{};
    next if $_ =~ m{^(?:https?:)?//};
    next if $_ =~ /^(?:mailto|tel|javascript|data):/;
    next unless $_ =~ m{^(?:assets/|cdn-cgi/)};
    print "$_\n";
  ' "$input_file" | sort -u > "$output_file"
}

collect_css_asset_refs() {
  local output_file="$1"

  : > "$output_file"
  find "$PUBLIC_DIR/assets" -name "*.css" -print0 2>/dev/null | while IFS= read -r -d '' css_file; do
    local css_relative_dir
    css_relative_dir="$(dirname "${css_file#"$PUBLIC_DIR"/}")"

    perl -nE '
      while (/url\(([^)]+)\)/g) {
        my $value = $1;
        $value =~ s/^["'"'"'"'"'"']//;
        $value =~ s/["'"'"'"'"'"']$//;
        say $value;
      }
    ' "$css_file" | while IFS= read -r asset_ref; do
      printf "%s\t%s\n" "$css_relative_dir" "$asset_ref" >> "$output_file"
    done
  done
}

resolve_css_asset_paths() {
  local input_file="$1"
  local output_file="$2"

  : > "$output_file"
  while IFS=$'\t' read -r base_dir asset_ref; do
    [ -n "$asset_ref" ] || continue

    case "$asset_ref" in
      http:*|https:*|//*) continue ;;
      data:*|mailto:*|tel:*|javascript:*|\#*) continue ;;
      /*)
        printf "%s\n" "${asset_ref#/}" >> "$output_file"
        ;;
      *)
        perl -MFile::Spec -e '
          my ($base, $asset) = @ARGV;
          print File::Spec->canonpath(File::Spec->catfile($base, $asset));
        ' "$base_dir" "$asset_ref" >> "$output_file"
        printf "\n" >> "$output_file"
        ;;
    esac
  done < "$input_file"

  perl -ne '
    chomp;
    s/\r//g;
    s/[?#].*$//;
    s{^\./}{};
    next if $_ eq q{};
    next unless $_ =~ m{^(?:assets/|cdn-cgi/)};
    print "$_\n";
  ' "$output_file" | sort -u > "$TMP_DIR/css-assets-final.txt"
  mv "$TMP_DIR/css-assets-final.txt" "$output_file"
}

copy_compliance_pages() {
  mkdir -p \
    "$PUBLIC_DIR/organizer" \
    "$PUBLIC_DIR/employer" \
    "$PUBLIC_DIR/volunteersapp" \
    "$PUBLIC_DIR/compliance" \
    "$PUBLIC_DIR/terms" \
    "$PUBLIC_DIR/privacy" \
    "$PUBLIC_DIR/aml-cft-guide" \
    "$PUBLIC_DIR/how-to-use" \
    "$PUBLIC_DIR/contact"

  cp "$SOURCE_DIR/styles.css" "$PUBLIC_DIR/styles.css"
  cp "$SOURCE_DIR/404.html" "$PUBLIC_DIR/404.html"
  cp "$SOURCE_DIR/organizer/index.html" "$PUBLIC_DIR/organizer/index.html"
  cp "$SOURCE_DIR/organizer/app.js" "$PUBLIC_DIR/organizer/app.js"
  cp "$SOURCE_DIR/employer/index.html" "$PUBLIC_DIR/employer/index.html"
  cp "$SOURCE_DIR/employer/app.js" "$PUBLIC_DIR/employer/app.js"
  cp "$SOURCE_DIR/volunteersapp/index.html" "$PUBLIC_DIR/volunteersapp/index.html"
  cp "$SOURCE_DIR/compliance/index.html" "$PUBLIC_DIR/compliance/index.html"
  cp "$SOURCE_DIR/terms/index.html" "$PUBLIC_DIR/terms/index.html"
  cp "$SOURCE_DIR/privacy/index.html" "$PUBLIC_DIR/privacy/index.html"
  cp "$SOURCE_DIR/aml-cft-guide/index.html" "$PUBLIC_DIR/aml-cft-guide/index.html"
  cp "$SOURCE_DIR/how-to-use/index.html" "$PUBLIC_DIR/how-to-use/index.html"
  cp "$SOURCE_DIR/contact/index.html" "$PUBLIC_DIR/contact/index.html"
}

require_tool curl
require_tool perl
require_tool find
require_tool sort
require_tool cp

rm -rf "$PUBLIC_DIR"
mkdir -p "$PUBLIC_DIR"

download_url "$SITE_BASE/sitemap.xml" "$TMP_DIR/sitemap.xml"
cp "$TMP_DIR/sitemap.xml" "$PUBLIC_DIR/sitemap.xml"

perl -0ne 'while (m{<loc>([^<]+)</loc>}g) { print "$1\n"; }' "$TMP_DIR/sitemap.xml" > "$TMP_DIR/site-urls.txt"

while IFS= read -r page_url; do
  [ -n "$page_url" ] || continue

  relative_path="$(printf "%s" "$page_url" | perl -0pe 's{^https?://[^/]+/?}{}')"

  case "$relative_path" in
    ""|"index.html")
      download_url "$SITE_BASE" "$PUBLIC_DIR/index.html"
      ;;
    privacy-policy.html)
      ;;
    compliance|compliance/|terms|terms/|privacy|privacy/|aml-cft-guide|aml-cft-guide/|how-to-use|how-to-use/|contact|contact/)
      ;;
    *.html)
      download_url "$SITE_BASE/$relative_path" "$PUBLIC_DIR/$relative_path"
      ;;
  esac
done < "$TMP_DIR/site-urls.txt"

collect_html_asset_paths "$TMP_DIR/html-assets-raw.txt"
filter_relative_paths "$TMP_DIR/html-assets-raw.txt" "$TMP_DIR/html-assets.txt"

while IFS= read -r asset_path; do
  [ -n "$asset_path" ] || continue
  download_relative_path "$asset_path"
done < "$TMP_DIR/html-assets.txt"

collect_css_asset_refs "$TMP_DIR/css-assets-raw.txt"
resolve_css_asset_paths "$TMP_DIR/css-assets-raw.txt" "$TMP_DIR/css-assets.txt"

while IFS= read -r asset_path; do
  [ -n "$asset_path" ] || continue
  download_relative_path "$asset_path"
done < "$TMP_DIR/css-assets.txt"

normalize_downloaded_html
copy_compliance_pages
rewrite_footer_links
modernize_marketing_navigation
customize_imt_page
normalize_marketing_internal_routes
modernize_marketing_navigation
highlight_volunteersapp_homepage
rebrand_wallet_experience
normalize_main_js_nav_routes
create_clean_url_aliases

printf "Hosting bundle ready in %s\n" "$PUBLIC_DIR"
printf "Contact email normalized to %s\n" "$SUPPORT_EMAIL"
