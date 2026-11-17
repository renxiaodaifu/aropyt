/* Native menus invoke these commands on the retained DOM target. All edits use
   insertHTML so WebKit owns undo, selection and the existing input/flush path. */
(() => {
    let cell = null;
    let image = null;
    let imageHandle = null;
    let imageSequence = 0;
    let savedRange = null;
    const content = () => document.getElementById('content');
    const selection = () => window.getSelection();
    document.addEventListener('selectionchange', () => {
        const s = selection();
        if (s.rangeCount && content()?.contains(s.anchorNode)) savedRange = s.getRangeAt(0).cloneRange();
    });
    function context(target) {
        cell = target.closest?.('td,th') || null;
        image = target.closest?.('img') || null;
        window.webkit?.messageHandlers.editingContext?.postMessage({table: !!cell, image: image ? {
            source: image.getAttribute('data-aropyt-image-source') || image.getAttribute('src') || '',
            resolved: image.src, alt: image.alt, width: image.getAttribute('width') || String(Math.round(image.getBoundingClientRect().width))
        } : null});
        updateImageHandle();
    }
    document.addEventListener('contextmenu', event => context(event.target));
    document.addEventListener('mousedown', event => { if (event.button === 2) context(event.target); });
    function replace(node, html) {
        if (content()?.contentEditable !== 'true') return false;
        content().focus();
        const range = document.createRange();
        if (node) {
            // Extend into adjacent editable text so WebKit replaces the whole
            // table rather than keeping its grid and inserting into its first cell.
            const before = document.createElement('span'), after = document.createElement('span');
            before.dataset.aropytEditBoundary = ''; after.dataset.aropytEditBoundary = '';
            before.textContent = '\u200b'; after.textContent = '\u200b';
            node.before(before); node.after(after);
            range.setStart(before.firstChild, 0); range.setEnd(after.firstChild, 1);
        }
        else if (savedRange && content().contains(savedRange.commonAncestorContainer)) {
            selection().removeAllRanges(); selection().addRange(savedRange);
            return document.execCommand('insertHTML', false, html);
        } else { range.selectNodeContents(content()); range.collapse(false); }
        selection().removeAllRanges(); selection().addRange(range);
        const result = document.execCommand('insertHTML', false, html);
        content().querySelectorAll('[data-aropyt-edit-boundary]').forEach(marker => marker.remove());
        content().dispatchEvent(new Event('input', {bubbles: true}));
        return result;
    }
    function normalizedTable(rows) {
        const table = document.createElement('table');
        const head = table.createTHead(), body = table.createTBody();
        rows.forEach((cells, index) => {
            const row = (index === 0 ? head : body).insertRow();
            cells.forEach(old => {
                const td = document.createElement(index === 0 ? 'th' : 'td');
                td.innerHTML = old.innerHTML;
                if (old.getAttribute('align')) td.setAttribute('align', old.getAttribute('align'));
                row.append(td);
            });
        });
        return table;
    }
    function blank() { const td = document.createElement('td'); td.innerHTML = '<br>'; return td; }
    window.aropytTableCommand = (action, args = {}) => {
        if (content()?.contentEditable !== 'true') return false;
        if (action === 'insert') {
            const rows = Array.from({length: args.rows + 1}, () => Array.from({length: args.columns}, blank));
            return replace(null, normalizedTable(rows).outerHTML + '<p><br></p>');
        }
        const original = cell?.closest('table');
        if (!original?.isConnected || original.querySelector('[colspan]:not([colspan="1"]),[rowspan]:not([rowspan="1"])')) return false;
        const r = cell.parentElement.rowIndex, c = cell.cellIndex;
        const rows = Array.from(original.rows, row => Array.from(row.cells, td => td.cloneNode(true)));
        if (action === 'deleteTable') return replace(original, '<p><br></p>');
        if (action === 'rowBefore' || action === 'rowAfter') rows.splice(r + (action === 'rowAfter' ? 1 : 0), 0, rows[0].map(blank));
        if (action === 'deleteRow') rows.splice(r, 1);
        if (action === 'columnBefore' || action === 'columnAfter') rows.forEach(row => row.splice(c + (action === 'columnAfter' ? 1 : 0), 0, blank()));
        if (action === 'deleteColumn') rows.forEach(row => row.splice(c, 1));
        if (['left', 'center', 'right'].includes(action)) rows.forEach(row => row[c]?.setAttribute('align', action));
        if (action === 'paste') {
            const grid = args.grid;
            const width = Math.max(rows[0].length, c + Math.max(...grid.map(row => row.length)));
            while (rows.length < r + grid.length) rows.push([]);
            rows.forEach(row => { while (row.length < width) row.push(blank()); });
            grid.forEach((row, y) => row.forEach((value, x) => {
                const td = rows[r + y][c + x]; td.replaceChildren();
                value.split('\n').forEach((line, i) => { if (i) td.append(document.createElement('br')); td.append(document.createTextNode(line)); });
            }));
        }
        if (!rows.length || !rows[0].length) return replace(original, '<p><br></p>');
        const replacement = normalizedTable(rows);
        const result = replace(original, replacement.outerHTML);
        cell = null;
        return result;
    };
    window.aropytInsertGrid = grid => {
        const rows = grid.map(row => row.map(value => { const td = blank(); td.textContent = value; td.innerHTML = td.innerHTML.replace(/\n/g, '<br>'); return td; }));
        return replace(null, normalizedTable(rows).outerHTML + '<p><br></p>');
    };
    window.aropytImageCommand = (action, args = {}) => {
        if (!image?.isConnected || content()?.contentEditable !== 'true') return false;
        const clone = image.cloneNode(true);
        if (action === 'alt') clone.alt = String(args.alt || '');
        if (action === 'width') {
            const width = Math.round(Number(args.width));
            if (!(width >= 1 && width <= 10000)) return false;
            clone.setAttribute('width', width); clone.removeAttribute('height');
            clone.style.removeProperty('width'); clone.style.removeProperty('height');
        }
        if (action === 'reset') {
            clone.removeAttribute('width'); clone.removeAttribute('height');
            clone.style.removeProperty('width'); clone.style.removeProperty('height');
        }
        if (action === 'replace') {
            clone.src = args.resolved;
            clone.setAttribute('data-aropyt-image-source', args.source);
        }
        const id = String(++imageSequence);
        clone.dataset.aropytImageEditId = id;
        const succeeded = replace(image, action === 'delete' ? '' : clone.outerHTML);
        image = content().querySelector('img[data-aropyt-image-edit-id="' + id + '"]');
        image?.removeAttribute('data-aropyt-image-edit-id');
        updateImageHandle();
        return succeeded;
    };
    function updateImageHandle() {
        if (!image?.isConnected || content()?.contentEditable !== 'true') {
            if (imageHandle) imageHandle.hidden = true;
            return;
        }
        if (!imageHandle) {
            imageHandle = document.createElement('button');
            imageHandle.id = 'aropyt-image-resize-handle';
            imageHandle.textContent = '↘';
            imageHandle.style.cssText = 'position:fixed;z-index:9999;width:22px;height:22px;padding:0;border:1px solid white;border-radius:4px;background:#1677ff;color:white;cursor:nwse-resize;touch-action:none';
            document.body.append(imageHandle);
            let drag = null;
            imageHandle.addEventListener('pointerdown', event => {
                if (!image) return;
                event.preventDefault();
                drag = {target: image, x:event.clientX, width:image.getBoundingClientRect().width,
                    style:image.getAttribute('style'), nextWidth:image.getBoundingClientRect().width};
                imageHandle.setPointerCapture(event.pointerId);
            });
            imageHandle.addEventListener('pointermove', event => {
                if (!drag || !drag.target.isConnected) return;
                drag.nextWidth = Math.round(Math.max(16, Math.min(10000, drag.width + event.clientX - drag.x)));
                drag.target.style.width = drag.nextWidth + 'px'; drag.target.style.height = 'auto';
                updateImageHandle();
            });
            const finish = (event, cancelled) => {
                if (!drag) return;
                const state = drag; drag = null; image = state.target;
                if (state.style === null) image.removeAttribute('style'); else image.setAttribute('style', state.style);
                if (!cancelled && state.nextWidth !== state.width) window.aropytImageCommand('width', {width:state.nextWidth});
                updateImageHandle();
            };
            imageHandle.addEventListener('pointerup', event => finish(event, false));
            imageHandle.addEventListener('pointercancel', event => finish(event, true));
            imageHandle.addEventListener('lostpointercapture', event => finish(event, true));
        }
        imageHandle.title = window.aropytImageResizeLabel || 'Resize image';
        imageHandle.setAttribute('aria-label', imageHandle.title);
        const rect = image.getBoundingClientRect();
        imageHandle.style.left = Math.max(0, rect.right - 18) + 'px';
        imageHandle.style.top = Math.max(0, rect.bottom - 18) + 'px';
        imageHandle.hidden = rect.bottom < 0 || rect.top > innerHeight;
    }
    document.addEventListener('click', event => {
        if (event.target === imageHandle) return;
        if (content()?.contains(event.target)) { image = event.target.closest?.('img') || null; updateImageHandle(); }
    });
    addEventListener('scroll', updateImageHandle, {passive:true});
    addEventListener('resize', updateImageHandle);
    document.addEventListener('paste', event => {
        const text = event.clipboardData?.getData('text/plain') || '';
        const html = event.clipboardData?.getData('text/html') || '';
        const anchor = selection()?.anchorNode;
        const targetCell = (anchor?.nodeType === 1 ? anchor : anchor?.parentElement)?.closest('td,th');
        if (text.includes('\t') && (targetCell || /<table[\s>]/i.test(html))) {
            cell = targetCell || null;
            event.preventDefault();
            event.stopPropagation(); // Excel can also supply a PNG of the cells.
            window.webkit?.messageHandlers.pasteTable?.postMessage({text, inTable: !!cell});
        }
    }, true);
    document.addEventListener('input', () => {
        content()?.querySelectorAll('[data-aropyt-edit-boundary]').forEach(marker => marker.remove());
        updateImageHandle();
    }, true);
})();
