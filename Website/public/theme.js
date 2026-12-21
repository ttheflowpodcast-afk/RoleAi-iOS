'use strict';
const themeKey='roleai.theme';
const themeModes=['system','light','dark'];
function usableTheme(mode) { return themeModes.includes(mode) ? mode : 'system'; }
let mode = 'system';
try { mode = usableTheme(localStorage.getItem(themeKey)); } catch {}
const media = matchMedia('(prefers-color-scheme: dark)');
function setAppearance() {
  document.documentElement.dataset.theme = mode==='system' ? (media.matches?'dark':'light') : mode;
  document.documentElement.dataset.appearance = mode;
}
setAppearance();
function applyControls() {
  const menu = document.getElementById('theme');
  if (!menu) return;
  menu.value = mode;
  menu.addEventListener('change', () => {
    mode=usableTheme(menu.value);
    try { localStorage.setItem(themeKey,mode); } catch {}
    setAppearance();
  });
}
document.addEventListener('DOMContentLoaded',applyControls,{once:true});
if (media.addEventListener) media.addEventListener('change',setAppearance);
else media.addListener(setAppearance);
