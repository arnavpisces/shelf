document.documentElement.classList.add("js")
const descriptions = {
  discover: 'Movie recommendations in Shelf’s Discover view',
  episodes: 'Season and episode menus with sample sources and quality filters',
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
