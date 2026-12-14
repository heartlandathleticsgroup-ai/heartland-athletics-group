// Geographic U.S. numbering-plan areas, 50 states and DC. Reconciled December 13, 2026.
// Official NANPA report: https://secure.nanpa.com/public-report/npa/geographic-use
// Refresh against the official report before public SMS release.
// Not proof of current physical location, mobile line type, number ownership or delivery consent.
const US_NPA=new Set("201 202 203 205 206 207 208 209 210 212 213 214 215 216 217 218 219 220 223 224 225 227 228 229 231 234 235 239 240 248 251 252 253 254 256 260 262 267 269 270 272 274 276 279 281 283 301 302 303 304 305 307 308 309 310 312 313 314 315 316 317 318 319 320 321 323 324 325 326 327 329 330 331 332 334 336 337 339 341 346 347 350 351 352 353 357 360 361 363 364 369 380 385 386 401 402 404 405 406 407 408 409 410 412 413 414 415 417 419 423 424 425 430 432 434 435 436 440 442 443 445 447 448 457 458 463 464 465 469 470 471 472 475 478 479 480 483 484 501 502 503 504 505 507 508 509 510 512 513 515 516 517 518 520 530 531 534 539 540 541 551 557 559 561 562 563 564 567 570 571 572 573 574 575 580 582 585 586 601 602 603 605 606 607 608 609 610 612 614 615 616 617 618 619 620 621 623 624 626 628 629 630 631 636 640 641 645 646 650 651 656 657 659 660 661 662 667 669 678 679 680 681 682 686 689 701 702 703 704 706 707 708 712 713 714 715 716 717 718 719 720 724 725 726 727 728 729 730 731 732 734 737 738 740 743 747 748 754 757 760 762 763 765 769 770 771 772 773 774 775 779 781 785 786 801 802 803 804 805 806 808 810 812 813 814 815 816 817 818 820 821 826 828 830 831 832 835 837 838 839 840 843 845 847 848 850 854 856 857 858 859 860 861 862 863 864 865 870 872 878 901 903 904 906 907 908 909 910 912 913 914 915 916 917 918 919 920 924 925 928 929 930 931 934 936 937 938 940 941 943 945 947 948 949 951 952 954 956 959 970 971 972 973 975 978 979 980 983 984 985 986 989".split(" "));
const CA_NPA=new Set("204 226 236 249 250 257 263 289 306 343 354 365 367 368 382 403 416 418 428 431 437 438 450 468 474 506 514 519 548 579 581 584 587 604 613 639 647 672 683 705 709 742 753 778 780 782 807 819 825 867 873 879 902 905 942".split(" "));
function normalizeNational(input){
 if(typeof input!=="string")return null;
 const raw=input.trim();
 if(!/^[+0-9(). -]+$/.test(raw))return null;
 let digits=raw.replace(/[(). -]/g,"");
 // Accept the ten-digit national number; optionally accept a pasted domestic country prefix.
 if(digits.startsWith("+1")&&digits.length===12)digits=digits.slice(2);
 else if(digits.startsWith("1")&&digits.length===11)digits=digits.slice(1);
 if(!/^[2-9][0-9]{2}[2-9][0-9]{6}$/.test(digits))return null;
 return "+1"+digits;
}

export function numberCountry(input){
 const n=normalizeNational(input);if(!n)return null;
 const code=n.slice(2,5);return US_NPA.has(code)?"US":CA_NPA.has(code)?"CA":null;
}
export function normalizeUSPhone(input){return numberCountry(input)==="US"?normalizeNational(input):null;}
export function normalizeNANPPhone(input){return numberCountry(input)?normalizeNational(input):null;}
// Canadian zones are prepared only; no consent, attestation or policy granted by this registry.
export const CANADIAN_ZONES=Object.freeze(Object.fromEntries(Object.entries({"AB":["America/Edmonton"],"BC":["America/Vancouver","America/Dawson_Creek","America/Fort_Nelson","America/Creston","America/Edmonton"],"MB":["America/Winnipeg"],"NB":["America/Moncton"],"NL":["America/St_Johns","America/Goose_Bay","America/Halifax","America/Blanc-Sablon"],"NS":["America/Halifax","America/Glace_Bay"],"NT":["America/Edmonton","America/Inuvik"],"NU":["America/Iqaluit","America/Rankin_Inlet","America/Resolute","America/Cambridge_Bay","America/Winnipeg","America/Edmonton","America/Atikokan"],"ON":["America/Toronto","America/Thunder_Bay","America/Atikokan","America/Winnipeg"],"PE":["America/Halifax"],"QC":["America/Toronto","America/Blanc-Sablon","America/Halifax"],"SK":["America/Regina","America/Swift_Current","America/Edmonton"],"YT":["America/Whitehorse","America/Dawson"]}).map(([k,v])=>[k,Object.freeze(v)])));
export function canadianTimezonePrepared(region,zone){return CANADIAN_ZONES[region]?.includes(zone)===true;}
