document.documentElement.classList.add("js")
const descriptions = {
  discover: 'Movie recommendations in Shelf’s Discover view',
  episodes: 'Season and episode menus with file size, resolution and sorting controls',
  player: 'Playback controls and subtitle settings over the Shelf title card'
}
const choices = document.querySelectorAll('[data-view]')
const preview = document.querySelector('#preview img')
for (const button of choices) {
  button.addEventListener('click', () => {
    const id = button.dataset.view
    for (const item of choices) item.setAttribute('aria-pressed', String(item === button))
    preview.src = 'assets/' + id + '.webp'
    preview.alt = descriptions[id]
  })
}

preview.addEventListener('load', () => preview.classList.add('loaded'))
preview.addEventListener('animationend', () => preview.classList.remove('loaded'))

function showGuide(id) {
  if (id === '#addons' || id === '#setup') document.querySelector(id).open = true
}
showGuide(location.hash)
window.addEventListener('hashchange', () => showGuide(location.hash))
for (const link of document.querySelectorAll('a[href="#addons"], a[href="#setup"]')) {
  link.addEventListener('click', () => showGuide(link.hash))
}
// Keep the native download link working even when scripts are disabled.
for (const link of document.querySelectorAll('a[href$=".dmg"]')) {
  link.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return
    showGuide('#setup')
    const guide = document.getElementById('setup')
    guide.querySelector('summary').focus({preventScroll: true})
    guide.scrollIntoView({block: 'start'})
  })
}

if ('IntersectionObserver' in window && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
  const light = document.querySelector('.light')
  const observer = new IntersectionObserver(entries => {
    for (const entry of entries) {
      if (entry.target === light) {
        light.classList.toggle('idle', !entry.isIntersecting)
      } else if (entry.isIntersecting) {
        entry.target.classList.add('visible')
        observer.unobserve(entry.target)
      }
    }
  })
  observer.observe(light)
  for (const block of document.querySelectorAll('.compare,.features h2,.tour,.extras,.install')) {
    observer.observe(block)
  }
}
