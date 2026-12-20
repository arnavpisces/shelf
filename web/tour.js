const views = {
  discover: ['The movie discovery screen', 'Discover · Curated demo library'],
  episodes: ['The season picker, synopsis and quality filters', 'Episode picker · Illustrative sources'],
  player: ['The compact timeline and attached subtitle panel', 'Subtitle controls · Big Buck Bunny, Blender Foundation']
}
const choices = document.querySelectorAll('[data-view]')
const preview = document.querySelector('#preview img')
for (const button of choices) {
  button.addEventListener('click', () => {
    const id = button.dataset.view
    for (const item of choices) item.setAttribute('aria-pressed', String(item === button))
    preview.src = 'assets/' + id + '.webp'
    preview.alt = views[id][0]
    document.querySelector('#preview figcaption').textContent = views[id][1]
  })
}
