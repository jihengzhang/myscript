(function () {
  'use strict';
  const search = document.getElementById('search');
  const count = document.getElementById('resultCount');
  const noResults = document.getElementById('noResults');
  const sections = Array.from(document.querySelectorAll('.searchable'));
  const home = document.body.dataset.page === 'index';
  const records = new Map((window.knowledgeIndex || []).map((record) => [record.id, record]));
  const originalText = new Map(sections.map((section) => [section, section.textContent]));
  const excerpts = new Map(sections.map((section) => [section, section.querySelector('.search-excerpt')?.textContent]));

  document.querySelectorAll('.nav-group a').forEach((link) => {
    const active = new URL(link.href).pathname === window.location.pathname;
    link.classList.toggle('active', active);
    if (active) link.setAttribute('aria-current', 'page');
  });

  function clearHighlights() {
    document.querySelectorAll('mark.search-hit').forEach((mark) => {
      mark.replaceWith(document.createTextNode(mark.textContent));
    });
    sections.forEach((section) => section.normalize());
  }

  function highlight(section, query) {
    const walker = document.createTreeWalker(section, NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        return node.nodeValue.trim() && !node.parentElement.closest('button, script, style, mark')
          ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
      }
    });
    const nodes = [];
    while (walker.nextNode()) nodes.push(walker.currentNode);
    nodes.forEach((node) => {
      const text = node.nodeValue;
      const lowerText = text.toLocaleLowerCase();
      const fragment = document.createDocumentFragment();
      let offset = 0;
      let index = lowerText.indexOf(query, offset);
      if (index < 0) return;
      while (index >= 0) {
        fragment.append(text.slice(offset, index));
        const mark = document.createElement('mark');
        mark.className = 'search-hit';
        mark.textContent = text.slice(index, index + query.length);
        fragment.append(mark);
        offset = index + query.length;
        index = lowerText.indexOf(query, offset);
      }
      fragment.append(text.slice(offset));
      node.replaceWith(fragment);
    });
  }

  function filterSections() {
    clearHighlights();
    const query = search.value.trim().toLocaleLowerCase();
    let matches = 0;
    sections.forEach((section) => {
      const record = records.get(section.dataset.record);
      const text = home && record ? record.text : originalText.get(section);
      const hit = !query || text.toLocaleLowerCase().includes(query);
      section.classList.toggle('hidden', !hit);
      const excerpt = section.querySelector('.search-excerpt');
      if (excerpt) {
        const index = query ? text.toLocaleLowerCase().indexOf(query) : -1;
        const start = Math.max(0, index - 45);
        excerpt.textContent = index >= 0
          ? (start ? '…' : '') + text.slice(start, start + Math.max(160, query.length + 90)) + '…'
          : excerpts.get(section);
      }
      if (hit) {
        matches += 1;
        if (query) {
          highlight(section, query);
          section.querySelectorAll('details').forEach((details) => { details.open = true; });
        }
      }
    });
    if (home) {
      document.querySelectorAll('.index-stage').forEach((stage) => {
        stage.classList.toggle('hidden', !stage.querySelector('.searchable:not(.hidden)'));
      });
    }
    noResults.classList.toggle('visible', Boolean(query) && matches === 0);
    count.textContent = home
      ? (query ? '找到 ' + matches + ' / ' + sections.length + ' 个章节' : '全部 ' + sections.length + ' 个章节')
      : (query ? (matches ? '本页包含匹配内容' : '本页无匹配') : '本页搜索 · 首页可搜索全站');
  }

  document.querySelectorAll('.command pre').forEach((pre) => {
    const button = document.createElement('button');
    button.className = 'copy';
    button.type = 'button';
    button.textContent = '复制';
    button.addEventListener('click', async () => {
      const text = pre.textContent.replace(/\n$/, '');
      try {
        if (navigator.clipboard && window.isSecureContext) {
          await navigator.clipboard.writeText(text);
        } else {
          const textarea = document.createElement('textarea');
          textarea.value = text;
          textarea.style.position = 'fixed';
          textarea.style.opacity = '0';
          document.body.appendChild(textarea);
          textarea.select();
          try {
            if (!document.execCommand('copy')) throw new Error('Clipboard unavailable');
          } finally {
            textarea.remove();
          }
        }
        button.textContent = '已复制';
      } catch (error) {
        button.textContent = '复制失败，请手动选择';
        console.error('Command copy failed:', error);
      }
      setTimeout(() => { button.textContent = '复制'; }, 1800);
    });
    pre.parentElement.appendChild(button);
  });

  search.addEventListener('input', filterSections);
  document.addEventListener('keydown', (event) => {
    const editing = event.target instanceof HTMLElement &&
      (event.target.matches('input, textarea, select') || event.target.isContentEditable);
    if ((event.ctrlKey || event.metaKey) && event.key.toLocaleLowerCase() === 'k' ||
        event.key === '/' && !editing) {
      event.preventDefault();
      search.focus();
      search.select();
    }
    if (event.key === 'Escape' && document.activeElement === search) {
      search.value = '';
      filterSections();
    }
  });
  filterSections();
}());
