const toggle = document.querySelector(".nav-toggle");
const navLinks = document.querySelector(".nav-links");

if (toggle && navLinks) {
  toggle.addEventListener("click", () => {
    const isOpen = navLinks.classList.toggle("open");
    toggle.setAttribute("aria-expanded", String(isOpen));
  });

  navLinks.querySelectorAll("a").forEach((link) => {
    link.addEventListener("click", () => {
      navLinks.classList.remove("open");
      toggle.setAttribute("aria-expanded", "false");
    });
  });
}

// The native details control works with keyboard, touch and without scripting.
const connectedMenu = document.querySelector(".connected-menu");
if (connectedMenu) {
  const summary = connectedMenu.querySelector("summary");
  const closeConnected = () => { connectedMenu.open = false; };
  document.addEventListener("click", event => {
    if (connectedMenu.open && !connectedMenu.contains(event.target)) closeConnected();
  });
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && connectedMenu.open) {
      closeConnected();
      summary?.focus();
      event.preventDefault();
    }
  });
  toggle?.addEventListener("click", closeConnected);
  connectedMenu.querySelectorAll("a").forEach(link => link.addEventListener("click", closeConnected));
}

const revealElements = document.querySelectorAll(".reveal");

// Never hide content. Animate only sections that begin below the viewport.
if ("IntersectionObserver" in window &&
    !(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches)) {
  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.remove("reveal-pending");
          entry.target.classList.add("visible");
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0 }
  );

  revealElements.forEach((element) => {
    if (element.getBoundingClientRect().top >= window.innerHeight) {
      element.classList.add("reveal-pending");
      observer.observe(element);
    }
  });
}

const interestSelect = document.querySelector('select[name="interest"]');

document.querySelectorAll("[data-interest]").forEach((link) => {
  link.addEventListener("click", () => {
    const selectedInterest = link.dataset.interest;

    if (interestSelect && selectedInterest) {
      interestSelect.value = selectedInterest;
    }

    try {
      sessionStorage.setItem("hagInterest", selectedInterest);
    } catch (error) {
      // The site still works when browser storage is unavailable.
    }
  });
});

if (interestSelect) {
  const params = new URLSearchParams(window.location.search);
  const queryInterest = params.get("interest");

  let storedInterest = "";

  try {
    storedInterest = sessionStorage.getItem("hagInterest") || "";
  } catch (error) {
    storedInterest = "";
  }

  const requestedInterest = queryInterest || storedInterest;

  if (requestedInterest) {
    const matchingOption = Array.from(interestSelect.options).find(
      (option) =>
        option.value === requestedInterest ||
        option.text === requestedInterest
    );

    if (matchingOption) {
      interestSelect.value = matchingOption.value;

      try {
        sessionStorage.removeItem("hagInterest");
      } catch (error) {
        // No action is needed when browser storage is unavailable.
      }
    }
  }
}

const currentYear = document.querySelector("[data-current-year]");

if (currentYear) {
  currentYear.textContent = new Date().getFullYear();
}


const contributorMarquee = document.querySelector("[data-contributor-marquee]");
const contributorTrack = document.querySelector("[data-contributor-track]");
const contributorEmpty = document.querySelector("[data-contributor-empty]");

if (contributorMarquee && contributorTrack) {
  fetch("/assets/data/gus-macker-contributors.json", { cache: "no-store" })
    .then((response) => {
      if (!response.ok) {
        throw new Error("Contributor data could not be loaded.");
      }

      return response.json();
    })
    .then((contributors) => {
      const names = Array.isArray(contributors)
        ? [...new Set(contributors.map((name) => String(name).trim()).filter(Boolean))]
        : [];

      if (!names.length) {
        return;
      }

      const repeatCount = names.length < 6 ? Math.ceil(6 / names.length) : 1;
      const displayNames = Array.from(
        { length: repeatCount },
        () => names
      ).flat();

      const buildSet = (hidden = false) => {
        const set = document.createElement("div");
        set.className = "contributor-set";

        if (hidden) {
          set.setAttribute("aria-hidden", "true");
        }

        displayNames.forEach((name) => {
          const nameItem = document.createElement("span");
          nameItem.className = "contributor-name";
          nameItem.textContent = name;
          set.appendChild(nameItem);

          const divider = document.createElement("span");
          divider.className = "contributor-divider";
          divider.setAttribute("aria-hidden", "true");
          divider.textContent = "•";
          set.appendChild(divider);
        });

        return set;
      };

      contributorTrack.replaceChildren(buildSet(false), buildSet(true));
      contributorMarquee.hidden = false;

      if (contributorEmpty) {
        contributorEmpty.hidden = true;
      }
    })
    .catch(() => {
      // Keep the friendly empty-state message visible if the list cannot load.
    });
}
