'use strict';
const language=document.querySelector('#lang');
language?.addEventListener('change',()=>{const target=language.value;if(/^\/(?:[a-z]{2}\/)?$/.test(target)) location.assign(target+location.hash);});
for(const group of document.querySelectorAll('.engine-list')){
 const items=[...group.querySelectorAll('details')];
 for(const panel of items)panel.addEventListener('toggle',()=>{if(panel.open)for(const other of items)if(other!==panel)other.open=false;});
}
