const find = id => document.getElementById(id);
const play = find('play');
const label = play.querySelector('span');
const expand = find('expand');
const dialog = document.querySelector('dialog');
let game;
let deadline;

find('controls').onclick = () => dialog.showModal();
find('close').onclick = () => dialog.close();
dialog.onclick = event => {
  const box = dialog.getBoundingClientRect();
  if (event.clientX < box.left || event.clientX > box.right ||
      event.clientY < box.top || event.clientY > box.bottom) dialog.close();
};
if (!document.fullscreenEnabled) expand.style.display = 'none';
expand.onclick = async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch { find('status').textContent = 'Fullscreen is unavailable in this browser.'; }
};
document.onfullscreenchange = () => {
  const full = !!document.fullscreenElement;
  expand.setAttribute('aria-label', full ? 'Exit fullscreen' : 'Enter fullscreen');
  expand.querySelector('path').setAttribute('d', full
    ? 'M9 4v5H4m16 0h-5V4M9 20v-5H4m11 5v-5h5'
    : 'M4 9V4h5m6 0h5v5M4 15v5h5m6 0h5v-5');
};

function reset(error = '') {
  clearTimeout(deadline);
  game?.remove();
  game = null;
  play.style.removeProperty('--loaded');
  play.disabled = false;
  label.textContent = error ? 'Try again' : 'Play game';
  find('status').textContent = error;
  play.focus({preventScroll:true});
}
function watchLoad() {
  clearTimeout(deadline);
  deadline = setTimeout(() => reset('Loading stalled. Check your connection and try again.'), 90000);
}
play.onclick = () => {
  if (game) return;
  play.disabled = true;
  label.textContent = 'Loading';
  find('status').textContent = '';
  game = document.createElement('iframe');
  game.title = 'CrazyCattle 3D';
  game.allow = 'fullscreen; autoplay';
  game.src = 'game/index.html?v=2.1';
  document.body.append(game);
  watchLoad();
};
window.addEventListener('message', event => {
  if (!game || event.source !== game.contentWindow || event.origin !== location.origin) return;
  const msg = event.data;
  if (msg === 'cattle:exit') return reset();
  if (msg.error) return reset(msg.error);
  if (msg.ready) {
    clearTimeout(deadline);
    dialog.close();
    game.classList.add('ready');
    game.contentWindow.focus();
  } else if (Number.isFinite(msg.progress)) {
    watchLoad();
    play.style.setProperty('--loaded', msg.progress);
    label.textContent = msg.progress >= 1 ? 'Starting' : Math.floor(100 * msg.progress) + '%';
  }
});
