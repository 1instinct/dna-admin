// The block editor for posts (/admin/posts/:id/edit), on Editor.js. The page loads Editor.js and
// its tools from the CDN (spree/admin/posts/_editor_scripts) and holds the URLs in
// #post-editor[data-config]; Spree::Admin::PostsController documents the JSON it talks to.
//
// Blocks are converted between Editor.js's tool data and the stored shape (Posts::Blocks) here,
// in toEditor and fromEditor, so the server and the storefront never see Editor.js's own format.
//
// Changes autosave two seconds after the last edit. A draft is saved in place; a published post
// keeps its live content and the changes go to this editor's autosave until Update. Every change
// carries lock_version, and a 409 shows who won with a choice to reload or keep these changes.
(function (window, document) {
  'use strict';

  var AUTOSAVE_MS = 2000;

  function PostEditor(root) {
    this.root = root;
    this.config = JSON.parse(root.getAttribute('data-config'));
    this.post = null;
    this.lockVersion = null;
    this.dirty = false;
    this.saving = null;
    this.timer = null;
    this.editor = null;
    this.q = function (sel) { return root.querySelector(sel); };
    this.qa = function (sel) { return Array.prototype.slice.call(root.querySelectorAll(sel)); };
    this.load();
  }

  // --- requests ----------------------------------------------------------------------------------

  function csrfToken() {
    var meta = document.querySelector('meta[name="csrf-token"]');
    return meta ? meta.getAttribute('content') : null;
  }

  // Resolves with the JSON; rejects with an Error carrying status, code and the body.
  function request(method, url, body) {
    var headers = { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' };
    var token = csrfToken();
    if (token) headers['X-CSRF-Token'] = token;
    var payload;
    if (body instanceof window.FormData) payload = body;
    else if (body !== undefined && body !== null) {
      headers['Content-Type'] = 'application/json';
      payload = JSON.stringify(body);
    }
    return window.fetch(url, { method: method, headers: headers, body: payload, credentials: 'same-origin' })
      .then(function (response) {
        return response.text().then(function (text) {
          var data = {};
          if (text) { try { data = JSON.parse(text); } catch (e) { data = {}; } }
          if (response.ok) return data;
          var error = data.error || {};
          var failure = new Error(error.message || ('The request failed (' + response.status + ').'));
          failure.status = response.status;
          failure.code = error.code || 'error';
          failure.body = data;
          throw failure;
        });
      }, function () {
        var failure = new Error('Could not reach the server. Your changes are kept here; check your connection.');
        failure.status = 0;
        failure.code = 'network';
        throw failure;
      });
  }

  function el(tag, attrs, children) {
    var node = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (key) {
      var value = attrs[key];
      if (value === null || value === undefined || value === false) return;
      if (key === 'text') node.textContent = value;
      else if (key === 'className') node.className = value;
      else if (key.indexOf('on') === 0) node.addEventListener(key.slice(2), value);
      else node.setAttribute(key, value);
    });
    (children || []).forEach(function (child) {
      if (child) node.appendChild(typeof child === 'string' ? document.createTextNode(child) : child);
    });
    return node;
  }

  function stripHtml(html) {
    var div = document.createElement('div');
    div.innerHTML = html || '';
    return (div.textContent || '').replace(/\s+/g, ' ').trim();
  }

  function flash(type, message) {
    if (typeof window.show_flash === 'function') window.show_flash(type, message);
  }

  // --- block conversion --------------------------------------------------------------------------

  function toEditor(doc) {
    return {
      blocks: ((doc && doc.blocks) || []).map(function (b) {
        var d = b.data || {};
        var data;
        switch (b.type) {
          case 'list':
            data = { style: d.style || 'unordered', meta: {}, items: (d.items || []).map(function (i) { return { content: i, meta: {}, items: [] }; }) };
            break;
          case 'image':
            data = { file: { url: d.url, asset_id: d.asset_id, alt: d.alt }, caption: d.caption || '', stretched: d.width === 'full', withBorder: false, withBackground: d.width === 'wide' };
            break;
          case 'table':
            data = { withHeadings: !!d.with_headings, content: d.content || [] };
            break;
          default:
            data = d;
        }
        return { id: b.id, type: b.type, data: data };
      })
    };
  }

  function flattenItems(items, out) {
    (items || []).forEach(function (item) {
      if (typeof item === 'string') out.push(item);
      else if (item) {
        out.push(item.content || '');
        flattenItems(item.items, out);
      }
    });
    return out;
  }

  function fromEditor(output) {
    return {
      version: 1,
      blocks: (output.blocks || []).map(function (b) {
        var d = b.data || {};
        var data;
        switch (b.type) {
          case 'list':
            data = { style: d.style === 'ordered' ? 'ordered' : 'unordered', items: flattenItems(d.items, []) };
            break;
          case 'image':
            var file = d.file || {};
            data = {
              url: file.url, asset_id: file.asset_id || null,
              alt: file.alt || stripHtml(d.caption), caption: d.caption || '',
              width: d.stretched ? 'full' : (d.withBackground ? 'wide' : 'normal')
            };
            break;
          case 'table':
            data = { with_headings: !!d.withHeadings, content: d.content || [] };
            break;
          case 'quote':
            data = { text: d.text || '', caption: d.caption || '' };
            break;
          default:
            data = d;
        }
        return { id: b.id, type: b.type, data: data };
      }).filter(function (b) {
        // An empty paragraph is the editor's resting caret, not content.
        return !(b.type === 'paragraph' && !stripHtml(b.data.text));
      })
    };
  }

  // --- media library picker ----------------------------------------------------------------------

  // Resolves with [{ url, asset_id, alt, thumbnail_url }] or null when closed.
  PostEditor.prototype.pickMedia = function (multiple) {
    var self = this;
    var modal = document.getElementById('post-media-modal');
    var grid = modal.querySelector('[data-role="media-grid"]');
    var search = modal.querySelector('[data-role="media-search"]');
    var chosen = [];
    var resolveFn;
    var done = false;

    function render(items) {
      grid.textContent = '';
      if (!items.length) grid.appendChild(el('p', { className: 'text-muted', text: 'No images yet. Upload one below.' }));
      items.forEach(function (item) {
        var button = el('button', {
          type: 'button', className: 'post-media__item', 'aria-pressed': 'false',
          title: item.filename || item.alt || '',
          onclick: function () {
            var index = chosen.indexOf(item);
            if (!multiple) { chosen = [item]; finish(); return; }
            if (index >= 0) chosen.splice(index, 1); else chosen.push(item);
            button.setAttribute('aria-pressed', index >= 0 ? 'false' : 'true');
          }
        }, [el('img', { src: item.thumbnail_url || item.url, alt: item.alt || '', loading: 'lazy' })]);
        grid.appendChild(button);
      });
    }

    function load() {
      var url = self.config.media_url + (search.value ? ('?q=' + encodeURIComponent(search.value)) : '');
      request('GET', url).then(function (body) { render(body.data || []); }, function (e) { flash('error', e.message); });
    }

    function finish() {
      if (done) return;
      done = true;
      window.jQuery(modal).modal('hide');
      resolveFn(chosen.length ? chosen : null);
    }

    var upload = modal.querySelector('[data-role="media-upload"]');
    var confirm = modal.querySelector('[data-role="media-confirm"]');
    confirm.classList.toggle('d-none', !multiple);
    search.value = '';
    search.oninput = function () { window.clearTimeout(search._t); search._t = window.setTimeout(load, 250); };
    upload.value = '';
    upload.onchange = function () {
      var files = Array.prototype.slice.call(upload.files || []);
      Promise.all(files.map(function (f) { return self.upload(f); })).then(function (items) {
        chosen = chosen.concat(items);
        finish();
      }, function (e) { flash('error', e.message); });
    };
    confirm.onclick = finish;
    window.jQuery(modal).off('hidden.bs.modal').on('hidden.bs.modal', function () { if (!done) { done = true; resolveFn(null); } });

    return new Promise(function (resolve) {
      resolveFn = resolve;
      load();
      window.jQuery(modal).modal('show');
    });
  };

  PostEditor.prototype.upload = function (file) {
    var form = new window.FormData();
    form.append('file', file);
    return request('POST', this.config.uploads_url, form).then(function (body) { return body.file; });
  };

  // --- custom tools ------------------------------------------------------------------------------

  function ButtonTool(opts) {
    this.data = { text: '', url: '', style: 'primary' };
    Object.assign(this.data, opts.data || {});
  }
  ButtonTool.toolbox = { title: 'Button', icon: '<svg width="17" height="15" viewBox="0 0 24 24"><rect x="2" y="7" width="20" height="10" rx="5" fill="none" stroke="currentColor" stroke-width="2"/></svg>' };
  ButtonTool.prototype.render = function () {
    var d = this.data;
    this.text = el('input', { className: 'form-control form-control-sm', placeholder: 'Button text', value: d.text, 'aria-label': 'Button text' });
    this.url = el('input', { className: 'form-control form-control-sm', placeholder: 'https://… or /path', value: d.url, 'aria-label': 'Button link' });
    this.style = el('select', { className: 'form-control form-control-sm', 'aria-label': 'Button style' }, [
      el('option', { value: 'primary', text: 'Primary' }), el('option', { value: 'secondary', text: 'Secondary' })
    ]);
    this.style.value = d.style;
    return el('div', { className: 'post-block post-block--button' }, [this.text, this.url, this.style]);
  };
  ButtonTool.prototype.save = function () {
    return { text: this.text.value.trim(), url: this.url.value.trim(), style: this.style.value };
  };
  ButtonTool.prototype.validate = function (data) { return !!data.url; };

  function makeProductTool(editor) {
    function ProductTool(opts) { this.data = opts.data || {}; }
    ProductTool.toolbox = { title: 'Product', icon: '<svg width="17" height="15" viewBox="0 0 24 24"><path d="M3 7l9-4 9 4v10l-9 4-9-4z" fill="none" stroke="currentColor" stroke-width="2"/></svg>' };
    ProductTool.prototype.render = function () {
      var self = this;
      var list = el('div', { className: 'post-block__results' });
      this.label = el('div', { className: 'post-block__chosen', text: this.data.slug ? ('Product: ' + this.data.slug) : 'No product chosen' });
      var input = el('input', { className: 'form-control form-control-sm', placeholder: 'Search products…', 'aria-label': 'Search products' });
      input.addEventListener('input', function () {
        window.clearTimeout(input._t);
        input._t = window.setTimeout(function () {
          request('GET', editor.config.products_url + '?q=' + encodeURIComponent(input.value)).then(function (body) {
            list.textContent = '';
            (body.data || []).forEach(function (p) {
              list.appendChild(el('button', { type: 'button', className: 'btn btn-sm btn-light mr-1 mb-1', text: p.name, onclick: function () {
                self.data = { slug: p.slug };
                self.label.textContent = 'Product: ' + p.name;
                list.textContent = '';
              } }));
            });
          });
        }, 250);
      });
      return el('div', { className: 'post-block post-block--product' }, [this.label, input, list]);
    };
    ProductTool.prototype.save = function () { return { slug: this.data.slug || '' }; };
    ProductTool.prototype.validate = function (data) { return !!data.slug; };
    return ProductTool;
  }

  function makeGalleryTool(editor) {
    function GalleryTool(opts) {
      this.data = { images: [], columns: 3 };
      Object.assign(this.data, opts.data || {});
    }
    GalleryTool.toolbox = { title: 'Gallery', icon: '<svg width="17" height="15" viewBox="0 0 24 24"><rect x="3" y="3" width="8" height="8" fill="none" stroke="currentColor" stroke-width="2"/><rect x="13" y="3" width="8" height="8" fill="none" stroke="currentColor" stroke-width="2"/><rect x="3" y="13" width="8" height="8" fill="none" stroke="currentColor" stroke-width="2"/><rect x="13" y="13" width="8" height="8" fill="none" stroke="currentColor" stroke-width="2"/></svg>' };
    GalleryTool.prototype.render = function () {
      var self = this;
      this.grid = el('div', { className: 'post-block__gallery' });
      this.columns = el('select', { className: 'form-control form-control-sm w-auto d-inline-block', 'aria-label': 'Columns' },
        [2, 3, 4].map(function (n) { return el('option', { value: String(n), text: n + ' columns' }); }));
      this.columns.value = String(this.data.columns);
      var add = el('button', { type: 'button', className: 'btn btn-sm btn-outline-secondary ml-2', text: 'Add images', onclick: function () {
        editor.pickMedia(true).then(function (items) {
          if (!items) return;
          items.forEach(function (i) { self.data.images.push({ url: i.large_url || i.url, asset_id: i.asset_id, alt: i.alt || '', caption: '' }); });
          self.draw();
        });
      } });
      this.draw();
      return el('div', { className: 'post-block post-block--gallery' }, [this.grid, el('div', { className: 'mt-2' }, [this.columns, add])]);
    };
    GalleryTool.prototype.draw = function () {
      var self = this;
      this.grid.textContent = '';
      this.data.images.forEach(function (img, index) {
        self.grid.appendChild(el('figure', { className: 'post-block__gallery-item' }, [
          el('img', { src: img.url, alt: img.alt || '' }),
          el('button', { type: 'button', className: 'btn btn-sm btn-light', 'aria-label': 'Remove image', text: '×', onclick: function () {
            self.data.images.splice(index, 1);
            self.draw();
          } })
        ]));
      });
    };
    GalleryTool.prototype.save = function () {
      return { images: this.data.images, columns: parseInt(this.columns.value, 10) };
    };
    GalleryTool.prototype.validate = function (data) { return data.images.length > 0; };
    return GalleryTool;
  }

  // --- loading and the editor --------------------------------------------------------------------

  PostEditor.prototype.load = function () {
    var self = this;
    request('GET', this.config.post_url).then(function (body) {
      self.setPost(body.data, true);
      self.status('idle', 'Last saved ' + new Date(body.data.updated_at).toLocaleString());
      self.startEditor(body.data.content);
      self.bindSidebar();
      if (body.autosave) self.offerAutosave(body.autosave);
    }, function (e) { self.status('error', e.message); });
  };

  PostEditor.prototype.tools = function () {
    var self = this;
    var w = window;
    var tools = {};
    if (w.Header) tools.heading = { class: w.Header, inlineToolbar: true, config: { levels: [2, 3, 4], defaultLevel: 2, placeholder: 'Heading' }, shortcut: 'CMD+SHIFT+H' };
    if (w.EditorjsList) tools.list = { class: w.EditorjsList, inlineToolbar: true, config: { defaultStyle: 'unordered' }, shortcut: 'CMD+SHIFT+L' };
    if (w.Quote) tools.quote = { class: w.Quote, inlineToolbar: true, config: { quotePlaceholder: 'Quote', captionPlaceholder: 'Who said it' } };
    if (w.ImageTool) {
      tools.image = {
        class: w.ImageTool,
        config: {
          captionPlaceholder: 'Caption (also used as the alt text)',
          features: { border: false, caption: true, stretch: true, background: true },
          uploader: {
            uploadByFile: function (file) { return self.upload(file).then(function (f) { return { success: 1, file: f }; }); },
            uploadByUrl: function (url) { return Promise.resolve({ success: 1, file: { url: url } }); }
          }
        }
      };
    }
    tools.gallery = makeGalleryTool(this);
    if (w.Embed) {
      tools.embed = { class: w.Embed, inlineToolbar: true, config: { services: { youtube: true, vimeo: true, codepen: true, soundcloud: { regex: /https?:\/\/soundcloud\.com\/([^\/\?\&]*\/[^\/\?\&]*)/, embedUrl: 'https://w.soundcloud.com/player/?url=https://soundcloud.com/<%= remote_id %>', html: '<iframe height="166" scrolling="no" frameborder="no" style="width:100%"></iframe>', height: 166, width: 600 } } } };
    }
    if (w.CodeTool) tools.code = { class: w.CodeTool, config: { placeholder: 'Code' } };
    if (w.Warning) tools.callout = { class: w.Warning, inlineToolbar: true, config: { titlePlaceholder: 'Title', messagePlaceholder: 'Message' } };
    if (w.Table) tools.table = { class: w.Table, inlineToolbar: true, config: { rows: 2, cols: 3, withHeadings: true } };
    if (w.Delimiter) tools.divider = w.Delimiter;
    tools.button = ButtonTool;
    tools.product = makeProductTool(this);
    if (w.Marker) tools.marker = { class: w.Marker, shortcut: 'CMD+SHIFT+M' };
    if (w.InlineCode) tools.inlineCode = { class: w.InlineCode, shortcut: 'CMD+SHIFT+C' };
    if (w.Underline) tools.underline = w.Underline;
    return tools;
  };

  PostEditor.prototype.startEditor = function (content) {
    var self = this;
    if (!window.EditorJS) {
      this.status('error', 'The editor could not load. Check that cdn.jsdelivr.net is reachable, then reload.');
      return;
    }
    this.editor = new window.EditorJS({
      holder: this.q('[data-role="canvas"]'),
      data: toEditor(content),
      tools: this.tools(),
      autofocus: !content || !(content.blocks || []).length,
      placeholder: 'Write, or press / to add a block…',
      inlineToolbar: ['bold', 'italic', 'underline', 'link', 'marker', 'inlineCode'],
      onChange: function () { self.changed(); },
      onReady: function () {
        if (window.DragDrop) new window.DragDrop(self.editor);
        if (window.Undo) new window.Undo({ editor: self.editor });
        self.updateCounts();
      }
    });
  };

  // --- state -------------------------------------------------------------------------------------

  PostEditor.prototype.setPost = function (post, fillFields) {
    this.post = post;
    this.lockVersion = post.lock_version;
    if (fillFields) {
      this.field('title').value = post.title || '';
      this.field('slug').value = post.slug || '';
      this.field('excerpt').value = post.excerpt || '';
      this.field('tags').value = (post.tags || []).join(', ');
      this.field('meta_title').value = post.meta_title || '';
      this.field('meta_description').value = post.meta_description || '';
      this.field('published_at').value = post.published_at ? toLocalInput(post.published_at) : '';
      this.setFeatured(post.featured_image);
      autoGrow(this.field('title'));
    } else if (!this.field('slug').value && post.slug) {
      this.field('slug').value = post.slug;
    }
    this.renderStatus();
    this.updateCounts();
  };

  PostEditor.prototype.field = function (name) {
    return this.q('[data-field="' + name + '"]');
  };

  PostEditor.prototype.attributes = function () {
    var self = this;
    return this.editor.save().then(function (output) {
      return {
        title: self.field('title').value,
        slug: self.field('slug').value,
        excerpt: self.field('excerpt').value,
        tags: self.field('tags').value.split(',').map(function (t) { return t.trim(); }).filter(Boolean),
        meta_title: self.field('meta_title').value,
        meta_description: self.field('meta_description').value,
        featured_asset_id: self.featuredAssetId || '',
        content: fromEditor(output)
      };
    });
  };

  PostEditor.prototype.changed = function () {
    var self = this;
    this.dirty = true;
    this.status('dirty', 'Unsaved changes');
    window.clearTimeout(this.timer);
    this.timer = window.setTimeout(function () { self.autosave(); }, AUTOSAVE_MS);
    this.updateCountsSoon();
  };

  // Runs one save at a time; a change made while saving schedules another.
  PostEditor.prototype.run = function (kind, fn) {
    var self = this;
    if (this.saving) return this.saving.then(function () { return self.run(kind, fn); });
    window.clearTimeout(this.timer);
    var wasDirty = this.dirty;
    this.dirty = false;
    this.status('saving', kind === 'autosave' ? 'Saving…' : 'Working…');
    this.saving = fn().then(function (result) {
      self.saving = null;
      return result;
    }, function (e) {
      self.saving = null;
      self.dirty = self.dirty || wasDirty;
      self.failed(e);
      throw e;
    });
    return this.saving;
  };

  PostEditor.prototype.autosave = function () {
    var self = this;
    if (!this.dirty || !this.editor) return Promise.resolve();
    return this.run('autosave', function () {
      return self.attributes().then(function (attrs) {
        return request('PATCH', self.config.autosave_url, { post: attrs, lock_version: self.lockVersion });
      }).then(function (body) {
        if (body.saved === 'post') self.setPost(body.data, false);
        self.status(self.dirty ? 'dirty' : 'saved', self.dirty ? 'Unsaved changes'
          : (body.saved === 'revision' ? 'Changes saved privately. Update to publish them.' : 'Draft saved') + ' · ' + timeNow());
      });
    }).catch(function () {});
  };

  PostEditor.prototype.save = function () {
    var self = this;
    if (this.post.status === 'published') return this.publish();
    return this.run('save', function () {
      return self.attributes().then(function (attrs) {
        return request('PATCH', self.config.post_url, { post: attrs, lock_version: self.lockVersion });
      }).then(function (body) {
        self.setPost(body.data, false);
        self.status('saved', 'Saved · ' + timeNow());
      });
    });
  };

  PostEditor.prototype.publish = function () {
    var self = this;
    var at = this.field('published_at').value;
    return this.run('publish', function () {
      return self.attributes().then(function (attrs) {
        return request('POST', self.config.publish_url, {
          post: attrs, lock_version: self.lockVersion,
          published_at: at ? new Date(at).toISOString() : null
        });
      }).then(function (body) {
        var wasLive = self.post.display_status === 'published';
        self.setPost(body.data, false);
        var p = body.data;
        var message = p.display_status === 'scheduled' ? 'Scheduled for ' + new Date(p.published_at).toLocaleString()
          : (wasLive ? 'Updated' : 'Published');
        self.status('saved', message + ' · ' + timeNow());
        flash('success', message + '.');
      });
    });
  };

  PostEditor.prototype.unpublish = function () {
    var self = this;
    return this.run('unpublish', function () {
      return request('POST', self.config.unpublish_url, { lock_version: self.lockVersion }).then(function (body) {
        self.setPost(body.data, false);
        self.status('saved', 'Moved back to draft · ' + timeNow());
      });
    });
  };

  PostEditor.prototype.failed = function (e) {
    if (e.code === 'conflict') {
      this.showConflict(e.body && e.body.data);
      return;
    }
    var details = e.body && e.body.error && e.body.error.details;
    this.status('error', details && details.length ? details.join(' ') : e.message);
  };

  PostEditor.prototype.showConflict = function (theirs) {
    var self = this;
    var banner = this.q('[data-role="conflict"]');
    banner.classList.remove('d-none');
    this.status('error', 'Not saved: someone else changed this post.');
    banner.querySelector('[data-action="reload"]').onclick = function () {
      self.dirty = false;
      window.location.reload();
    };
    banner.querySelector('[data-action="overwrite"]').onclick = function () {
      if (theirs) self.lockVersion = theirs.lock_version;
      banner.classList.add('d-none');
      self.dirty = true;
      self.autosave();
    };
  };

  PostEditor.prototype.offerAutosave = function (autosave) {
    var self = this;
    var banner = this.q('[data-role="autosave"]');
    banner.querySelector('[data-role="autosave-time"]').textContent = new Date(autosave.updated_at).toLocaleString();
    banner.classList.remove('d-none');
    banner.querySelector('[data-action="restore-autosave"]').onclick = function () {
      self.field('title').value = autosave.title || '';
      self.field('excerpt').value = autosave.excerpt || '';
      self.editor.render(toEditor(autosave.content)).then(function () { self.changed(); });
      banner.classList.add('d-none');
    };
    banner.querySelector('[data-action="dismiss-autosave"]').onclick = function () { banner.classList.add('d-none'); };
  };

  // --- sidebar -----------------------------------------------------------------------------------

  PostEditor.prototype.bindSidebar = function () {
    var self = this;
    ['title', 'slug', 'excerpt', 'tags', 'meta_title', 'meta_description'].forEach(function (name) {
      self.field(name).addEventListener('input', function () {
        if (name === 'title') autoGrow(self.field('title'));
        self.changed();
        self.updateCounts();
      });
    });
    this.field('title').addEventListener('keydown', function (event) {
      if (event.key === 'Enter') {
        event.preventDefault();
        if (self.editor) self.editor.caret.setToFirstBlock('start');
      }
    });
    this.field('published_at').addEventListener('change', function () { self.renderStatus(); });
    this.root.addEventListener('click', function (event) {
      var button = event.target.closest('[data-action]');
      if (!button) return;
      var action = button.getAttribute('data-action');
      if (action === 'save') self.save().catch(function () {});
      else if (action === 'publish') self.publish().catch(function () {});
      else if (action === 'unpublish') self.unpublish().catch(function () {});
      else if (action === 'preview') self.preview();
      else if (action === 'new-preview-link') self.rotatePreview();
      else if (action === 'featured') self.chooseFeatured();
      else if (action === 'remove-featured') { self.setFeatured(null); self.changed(); }
      else if (action === 'revisions') self.loadRevisions();
      else if (action === 'focus') self.toggleFocus();
    });
    document.addEventListener('keydown', function (event) {
      if ((event.metaKey || event.ctrlKey) && event.key === 's') {
        event.preventDefault();
        self.save().catch(function () {});
      }
    });
    window.addEventListener('beforeunload', function (event) {
      if (self.dirty || self.saving) {
        event.preventDefault();
        event.returnValue = '';
      }
    });
  };

  PostEditor.prototype.renderStatus = function () {
    var p = this.post;
    var display = p.display_status;
    var badge = this.q('[data-role="status-badge"]');
    badge.textContent = display.charAt(0).toUpperCase() + display.slice(1);
    badge.className = 'badge post-status post-status--' + display;
    var future = this.field('published_at').value && new Date(this.field('published_at').value) > new Date();
    var publish = this.q('[data-action="publish"]');
    publish.textContent = p.status === 'published' ? (future ? 'Reschedule' : 'Update') : (future ? 'Schedule' : 'Publish');
    this.q('[data-action="save"]').classList.toggle('d-none', p.status === 'published');
    this.q('[data-action="unpublish"]').classList.toggle('d-none', p.status !== 'published');
    var live = this.q('[data-role="live-link"]');
    live.classList.toggle('d-none', !p.live_url);
    if (p.live_url) live.href = p.live_url;
  };

  PostEditor.prototype.preview = function () {
    var self = this;
    var win = window.open('about:blank', '_blank');
    var go = function () {
      if (!self.post.preview_url) {
        if (win) win.close();
        flash('error', 'Set SITE_URL to the storefront address to preview posts.');
        return;
      }
      if (win) win.location = self.post.preview_url;
    };
    // A published post previews its private autosave only once Updated; drafts save first.
    (this.dirty ? this.autosave() : Promise.resolve()).then(go, go);
  };

  PostEditor.prototype.rotatePreview = function () {
    var self = this;
    if (!window.confirm('Make a new preview link? Anyone holding the old link loses access.')) return;
    request('POST', this.config.preview_token_url).then(function (body) {
      self.post.preview_url = body.data.preview_url;
      flash('success', 'New preview link made.');
    }, function (e) { flash('error', e.message); });
  };

  PostEditor.prototype.chooseFeatured = function () {
    var self = this;
    this.pickMedia(false).then(function (items) {
      if (!items) return;
      self.setFeatured({ id: items[0].asset_id, url: items[0].thumbnail_url || items[0].url, alt: items[0].alt });
      self.changed();
    });
  };

  PostEditor.prototype.setFeatured = function (image) {
    this.featuredAssetId = image ? image.id : null;
    var holder = this.q('[data-role="featured"]');
    holder.textContent = '';
    if (image) holder.appendChild(el('img', { src: image.large_url || image.url, alt: image.alt || '', className: 'img-fluid rounded' }));
    this.q('[data-action="remove-featured"]').classList.toggle('d-none', !image);
  };

  PostEditor.prototype.loadRevisions = function () {
    var self = this;
    var list = this.q('[data-role="revisions"]');
    list.textContent = 'Loading…';
    request('GET', this.config.revisions_url).then(function (body) {
      list.textContent = '';
      var items = (body.data || []).filter(function (r) { return r.kind !== 'autosave'; });
      if (!items.length) list.appendChild(el('p', { className: 'text-muted small mb-0', text: 'No saved versions yet.' }));
      items.forEach(function (r) {
        var label = { save: 'Saved', publish: 'Published', restore: 'Restored' }[r.kind] || r.kind;
        list.appendChild(el('div', { className: 'post-revision' }, [
          el('div', {}, [
            el('strong', { text: label }), ' ',
            el('span', { className: 'text-muted', text: new Date(r.created_at).toLocaleString() })
          ]),
          el('div', { className: 'small text-muted', text: (r.user ? r.user.email + ' · ' : '') + r.word_count + ' words' }),
          el('button', { type: 'button', className: 'btn btn-link btn-sm p-0', text: 'Restore this version', onclick: function () {
            if (!window.confirm('Replace the title, excerpt and content with this version? The current text is kept as a version too.')) return;
            self.restore(r.id);
          } })
        ]));
      });
    }, function (e) { list.textContent = e.message; });
  };

  PostEditor.prototype.restore = function (revisionId) {
    var self = this;
    var url = this.config.revisions_url.replace(/\.json$/, '') + '/' + revisionId + '/restore.json';
    // Save what's on screen first so it can be restored in turn.
    var first = this.post.status === 'published' ? Promise.resolve() : this.save();
    return first.then(function () {
      return self.run('restore', function () {
        return request('POST', url, { lock_version: self.lockVersion }).then(function (body) {
          self.setPost(body.data, true);
          return self.editor.render(toEditor(body.data.content));
        }).then(function () {
          self.dirty = false;
          self.status('saved', 'Version restored · ' + timeNow());
          self.loadRevisions();
        });
      });
    }).catch(function () {});
  };

  PostEditor.prototype.toggleFocus = function () {
    document.body.classList.toggle('post-editor-focus');
  };

  // --- counts and status line --------------------------------------------------------------------

  PostEditor.prototype.updateCountsSoon = function () {
    var self = this;
    window.clearTimeout(this.countTimer);
    this.countTimer = window.setTimeout(function () { self.updateCounts(); }, 400);
  };

  PostEditor.prototype.updateCounts = function () {
    var canvas = this.q('[data-role="canvas"]');
    var words = ((canvas && canvas.innerText) || '').match(/[\p{L}\p{N}][\p{L}\p{N}'’-]*/gu) || [];
    var minutes = Math.max(1, Math.ceil(words.length / 225));
    this.q('[data-role="counts"]').textContent = words.length + ' words · ' + minutes + ' min read';
    var mt = this.field('meta_title');
    var md = this.field('meta_description');
    this.q('[data-role="meta-title-count"]').textContent = (mt.value || this.field('title').value).length + ' / 60';
    this.q('[data-role="meta-description-count"]').textContent = md.value.length + ' / 160';
  };

  PostEditor.prototype.status = function (state, text) {
    var line = this.q('[data-role="save-status"]');
    line.textContent = text;
    line.setAttribute('data-state', state);
  };

  function timeNow() {
    return new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  }

  function toLocalInput(iso) {
    var d = new Date(iso);
    var pad = function (n) { return (n < 10 ? '0' : '') + n; };
    return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + 'T' + pad(d.getHours()) + ':' + pad(d.getMinutes());
  }

  function autoGrow(textarea) {
    textarea.style.height = 'auto';
    textarea.style.height = textarea.scrollHeight + 'px';
  }

  window.PostEditor = PostEditor;
  window.PostEditor.toEditor = toEditor;
  window.PostEditor.fromEditor = fromEditor;

  document.addEventListener('DOMContentLoaded', function () {
    var root = document.getElementById('post-editor');
    if (root) root.postEditor = new PostEditor(root);
  });
})(window, document);
