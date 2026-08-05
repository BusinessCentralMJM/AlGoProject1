// Welcome to your new AL extension.
// Remember that object names and IDs should be unique across all extensions.
// AL snippets start with t*, like tpageext - give them a try and happy coding!

pageextension 55000 CustomerCardExt extends "Customer Card"
{
    trigger OnOpenPage();
    begin
        Message('App published: Hello world Card version 2.1.');
    end;
}
