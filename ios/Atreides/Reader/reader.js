/* Adapted from https://github.com/lnreader/lnreader
   Copyright (c) 2021 Rajarshee Chatterjee, MIT */
(function () {
  var root = document.scrollingElement;
  var main = document.querySelector('main');
  var BLOCKS = 'p,li,h1,h2,h3,h4,h5,h6,blockquote,td,th,dt,dd,pre,figcaption,div,section,article';
  var ready = false;
  var pending = 0;
  function distance() { return root.scrollHeight - window.innerHeight; }
  function clamp(value) { return Math.min(1, Math.max(0, value)); }
  function fraction() { return distance() <= 1 ? 1 : clamp(root.scrollTop / distance()); }
  function report() { pending = 0; if (ready) Reader.onProgress(fraction()); }
  function moveTo(value) { root.scrollTop = value * Math.max(0, distance()); }
  function textNodes() {
    var walker = document.createTreeWalker(main, NodeFilter.SHOW_TEXT);
    var nodes = [];
    while (walker.nextNode()) nodes.push(walker.currentNode);
    return nodes;
  }
  function offsetOf(container, offset) {
    if (!main.contains(container)) return main.textContent.length;
    var before = document.createRange();
    before.selectNodeContents(main);
    before.setEnd(container, offset);
    return before.toString().length;
  }
  function wrap(start, end, create) {
    var position = 0;
    textNodes().forEach(function (node) {
      var length = node.length;
      var from = Math.max(start - position, 0);
      var to = Math.min(end - position, length);
      position += length;
      if (from >= to || !node.data.trim()) return;
      if (to < length) node.splitText(to);
      var part = from > 0 ? node.splitText(from) : node;
      var mark = create();
      part.parentNode.insertBefore(mark, part);
      mark.appendChild(part);
    });
  }
  function unwrap(selector) {
    document.querySelectorAll(selector).forEach(function (mark) {
      while (mark.firstChild) mark.parentNode.insertBefore(mark.firstChild, mark);
      mark.remove();
    });
    main.normalize();
  }
  function squash(text) { return text.replace(/\s+/g, ''); }
  function locate(highlight) {
    var text = main.textContent;
    var quote = squash(highlight.quote);
    if (squash(text.slice(highlight.start, highlight.end)) === quote) return [highlight.start, highlight.end];
    var places = [];
    for (var i = 0; i < text.length; i++) if (/\S/.test(text[i])) places.push(i);
    var found = squash(text).indexOf(quote);
    return found < 0 ? null : [places[found], places[found + quote.length - 1] + 1];
  }
  window.paintHighlights = function () {
    unwrap('mark[data-highlight]');
    JSON.parse(Reader.highlights()).forEach(function (highlight) {
      var place = locate(highlight);
      if (!place) return;
      wrap(place[0], place[1], function () {
        var mark = document.createElement('mark');
        mark.id = 'highlight-' + highlight.id;
        mark.dataset.highlight = highlight.id;
        mark.style.backgroundColor = highlight.color;
        return mark;
      });
    });
  };
  window.takeSelection = function () {
    var selection = window.getSelection();
    var quote = selection.toString().trim();
    if (!quote) return null;
    var selected = selection.getRangeAt(0);
    var top = selected.getBoundingClientRect().top + root.scrollTop;
    var result = {
      start: offsetOf(selected.startContainer, selected.startOffset),
      end: offsetOf(selected.endContainer, selected.endOffset),
      quote: quote,
      fraction: clamp(top / Math.max(1, distance()))
    };
    selection.removeAllRanges();
    return result;
  };
  window.passages = function () {
    var position = 0;
    var blocks = [];
    textNodes().forEach(function (node) {
      var element = node.parentElement.closest(BLOCKS) || main;
      var last = blocks[blocks.length - 1];
      if (last && last.element === element) last.text += node.data;
      else blocks.push({ element: element, start: position, text: node.data });
      position += node.length;
    });
    var result = [];
    blocks.forEach(function (block) {
      if (block.element !== main && block.element.getBoundingClientRect().bottom < 0) return;
      var sentence = /[^.!?…。！？]+[.!?…。！？]*["'”’)\]]*\s*/g;
      var match;
      while ((match = sentence.exec(block.text))) {
        if (!/[^\s\W]|[^\x00-\x7F]/.test(match[0])) continue;
        var start = block.start + match.index;
        result.push({ start: start, end: start + match[0].length, text: match[0].trim() });
      }
    });
    return result;
  };
  window.showSpoken = function (start, end) {
    unwrap('mark[data-spoken]');
    var first = null;
    wrap(start, end, function () {
      var mark = document.createElement('mark');
      mark.dataset.spoken = '';
      first = first || mark;
      return mark;
    });
    if (!first) return;
    var box = first.getBoundingClientRect();
    if (box.top < 0 || box.bottom > window.innerHeight * 0.75) {
      window.scrollBy({ top: box.top - window.innerHeight * 0.2, behavior: 'smooth' });
    }
  };
  window.hideSpoken = function () { unwrap('mark[data-spoken]'); };
  window.applyStyle = function (style) {
    var place = fraction();
    document.documentElement.style.cssText = style;
    moveTo(place);
  };
  window.turnPage = function (direction) {
    window.scrollBy({ top: direction * window.innerHeight * 0.9, behavior: 'smooth' });
  };
  var scrolling = 0;
  var ending = 0;
  window.autoScroll = function (speed) {
    cancelAnimationFrame(scrolling);
    clearTimeout(ending);
    scrolling = 0;
    if (!speed) return;
    var last = 0;
    var position = root.scrollTop;
    var step = function (now) {
      // A finger moved the page
      if (Math.abs(root.scrollTop - position) > 2) position = root.scrollTop;
      position += last ? speed * Math.min(now - last, 100) / 1000 : 0;
      last = now;
      root.scrollTop = position;
      if (position >= distance()) {
        // Leaves time to read what is on screen, which is all of a short chapter
        ending = setTimeout(Reader.onScrollEnd, 8000);
        return;
      }
      scrolling = requestAnimationFrame(step);
    };
    scrolling = requestAnimationFrame(step);
  };
  window.addEventListener('scroll', function () {
    if (!pending) pending = setTimeout(report, 150);
  }, { passive: true });
  window.addEventListener('load', function () {
    window.paintHighlights();
    var anchor = document.body.dataset.anchor;
    var target = anchor && document.getElementById(anchor);
    var found = document.body.dataset.found;
    if (found) {
      wrap(+found.split(',')[0], +found.split(',')[1], function () {
        var mark = document.createElement('mark');
        mark.dataset.found = '';
        target = target || mark;
        return mark;
      });
    }
    if (target) {
      target.scrollIntoView({ block: target.matches('mark') ? 'center' : 'start' });
    } else {
      moveTo(parseFloat(document.body.dataset.fraction));
    }
    ready = true;
    report();
    Reader.onReady();
  });
  document.addEventListener('click', function (event) {
    if (event.target.closest('#reader-next')) { Reader.onNext(); return; }
    if (event.target.closest('a[href], summary')) return;
    if (String(window.getSelection())) return;
    var mark = event.target.closest('mark[data-highlight]');
    if (mark) Reader.onHighlight(mark.dataset.highlight); else Reader.onTap();
  });
})();
