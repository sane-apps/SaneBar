// Keep attribution in this tab. A plain link still works without storage.
(() => {
  const query = new URLSearchParams(location.search);
  const incoming = query.get('ref') || query.get('utm_campaign') || query.get('utm_source');
  const clean = value => (value || '').replace(/[^A-Za-z0-9_-]/g, '-').slice(0, 100);
  let campaign = clean(incoming);
  try {
    if (campaign) sessionStorage.setItem('saneCampaign', campaign);
    else campaign = clean(sessionStorage.getItem('saneCampaign'));
  } catch { /* Private browsing may disable storage. */ }

  // Our own App Store listings, with Apple's media type: 8 for iPhone and iPad, 12 for Mac only.
  const mediaTypes = { 6759464256: '8', 6758898132: '8', 6770391054: '8', 6759330868: '12' };
  const ownListing = url => url.origin === 'https://apps.apple.com' &&
    mediaTypes[url.pathname.match(/\/id(\d+)\/?$/)?.[1]];

  const isCheckout = url => url.origin === 'https://go.saneapps.com' &&
    /^\/buy\/(saneclip|sanehosts|saneclick|bundle|sane-bundle|license-kit)\/?$/.test(url.pathname);

  if (campaign) {
    for (const link of document.querySelectorAll('a[href]')) {
      const url = new URL(link.href, location.href);
      if (isCheckout(url)) url.searchParams.set('ref', campaign);
      else if (ownListing(url)) {
        // Apple counts a campaign only when our provider number comes with it.
        url.searchParams.set('pt', '128416592');
        url.searchParams.set('ct', campaign.slice(0, 40));
        url.searchParams.set('mt', ownListing(url));
      } else continue;
      link.href = url.href;
    }
  }

  document.addEventListener('click', event => {
    const link = event.target.closest('a[href]');
    if (!link || event.defaultPrevented || event.button !== 0 || event.altKey) return;
    const url = new URL(link.href);
    if (!isCheckout(url)) return;
    event.preventDefault();
    if (campaign) url.searchParams.set('ref', campaign);
    const form = document.createElement('form');
    form.method = 'post';
    form.action = url.href;
    form.target = event.ctrlKey || event.metaKey || event.shiftKey ? '_blank' : link.target || '_self';
    form.rel = 'noopener';
    document.body.append(form);
    form.submit();
    form.remove();
  });
})();
