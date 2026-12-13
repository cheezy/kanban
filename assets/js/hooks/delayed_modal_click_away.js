// Closes a delayed modal (KanbanWeb.DelayedModal, close_on_click_away) when the
// primary button goes down outside its container, by running the modal's
// data-cancel commands as its close button does. data-cancel sits on the hook's
// own element, so it is read from this.el, not from a descendant. A press on the
// scroll layer's scrollbar is not a click outside: it only scrolls the modal.
const DelayedModalClickAway = {
  mounted() {
    this.clickAwayHandler = null;

    // Wait out the click that opened the modal.
    this.openTimer = setTimeout(() => {
      this.clickAwayHandler = (event) => {
        if (event.button !== 0) return;

        const container = this.el.querySelector('[data-modal-container]');
        if (!container || container.contains(event.target)) return;
        if (onScrollbar(event)) return;

        const cancel = this.el.getAttribute('data-cancel');
        if (cancel) window.liveSocket.execJS(this.el, cancel);
      };

      document.addEventListener('mousedown', this.clickAwayHandler);
    }, 200);
  },

  destroyed() {
    clearTimeout(this.openTimer);

    if (this.clickAwayHandler) {
      document.removeEventListener('mousedown', this.clickAwayHandler);
    }
  }
}

function onScrollbar(event) {
  const target = event.target;
  return target instanceof HTMLElement &&
    (event.offsetX > target.clientWidth || event.offsetY > target.clientHeight);
}

export default DelayedModalClickAway
